package main

import (
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func resetSIMRecovery() {
	simRecovery.failingSince, simRecovery.nextRestart, simRecovery.nextFlight, simRecovery.restarts = time.Time{}, time.Time{}, time.Time{}, 0
	simRecoveryBusy.Store(false)
}

func TestSIMRecoveryTiming(t *testing.T) {
	var s simRecoveryState
	base := time.Unix(1000, 0)
	at := func(sec int, sim, network string) simAction {
		return s.observe(base.Add(time.Duration(sec)*time.Second), sim, network)
	}
	for _, c := range []struct {
		sec          int
		sim, network string
		want         simAction
	}{
		{0, "就绪", "已注册", simNothing},
		{10, "未就绪", "状态未知", simNothing}, // just pulled
		{40, "未就绪", "状态未知", simNothing},
		{56, "未就绪", "状态未知", simRestartModule},
		{70, "未就绪", "状态未知", simNothing}, // restarting: wait 2 minutes
		{170, "未就绪", "状态未知", simNothing},
		{176, "未就绪", "状态未知", simRestartModule},
		{470, "未就绪", "状态未知", simNothing}, // then 5
		{476, "未就绪", "状态未知", simRestartModule},
		{1076, "未就绪", "状态未知", simRestartModule}, // then 10
		{2870, "未就绪", "状态未知", simNothing},       // then every 30
		{2876, "未就绪", "状态未知", simRestartModule},
		{4676, "未就绪", "状态未知", simRestartModule},
		{4700, "就绪", "正在搜索", simNothing}, // read again: start over
		{4710, "未就绪", "状态未知", simNothing},
		{4740, "就绪", "已注册", simNothing}, // a short glitch never restarts it
		{4800, "未就绪", "状态未知", simNothing},
		{4846, "未就绪", "状态未知", simRestartModule},
		{4900, "需要 PIN", "未注册", simNothing}, // a locked card is readable
		{5000, "需要 PUK", "未注册", simNothing},
		{5100, "就绪", "未注册", simCheckFlightMode},
	} {
		if got := at(c.sec, c.sim, c.network); got != c.want {
			t.Fatalf("%d s %s/%s: got %d want %d", c.sec, c.sim, c.network, got, c.want)
		}
	}
}

// A fake HiDeck with one module; returns the management calls it received.
func fakeHideck(t *testing.T, policy string) *[]string {
	t.Helper()
	var calls []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
			w.WriteHeader(401)
			return
		}
		b, _ := io.ReadAll(r.Body)
		calls = append(calls, r.Method+" "+r.URL.Path+" "+string(b))
		if strings.HasSuffix(r.URL.Path, "/policy") {
			io.WriteString(w, policy)
			return
		}
		io.WriteString(w, `{"status":"ok"}`)
	}))
	cfg := filepath.Join(t.TempDir(), "config.yaml")
	if err := os.WriteFile(cfg, []byte("web:\n  password: test-only\n"), 0600); err != nil {
		t.Fatal(err)
	}
	oldUp, oldCfg, oldAT, oldView, oldStart := upstream, configPath, phoneAT, phone.view, startSIMRecovery
	upstream, configPath = srv.URL, cfg
	startSIMRecovery = func(f func()) { f() }
	phone.view = phoneView{State: "idle", Available: true}
	phone.publish()
	resetSIMRecovery()
	t.Cleanup(func() {
		srv.Close()
		upstream, configPath, phoneAT, phone.view, startSIMRecovery = oldUp, oldCfg, oldAT, oldView, oldStart
		phone.publish()
		resetSIMRecovery()
		diagnosticCache.next, diagnosticCache.phase, diagnosticCache.noQCSQ, diagnosticCache.qcsqFails = time.Time{}, 0, false, 0
	})
	return &calls
}

func TestUnreadableSIMRestartsModuleOnlyWhenIdle(t *testing.T) {
	t.Setenv("VOICE_WEB_DEVICE_ID", "sim1")
	calls := fakeHideck(t, "")
	phoneAT = func(_, command string) (string, error) { return "", errors.New("CME ERROR: 13") }
	diagnosticCache.next, diagnosticCache.phase, diagnosticCache.noQCSQ, diagnosticCache.qcsqFails = time.Time{}, 0, false, 0
	round := func() {
		diagnosticCache.next = time.Time{}
		for i := 0; i < 4; i++ {
			sampleNetworkIdle()
		}
	}
	round()
	if wait := time.Until(diagnosticCache.next); wait > simRetryInterval {
		t.Fatal("unreadable card is not sampled faster:", wait)
	}
	if len(*calls) != 0 {
		t.Fatal("restarted at once:", *calls)
	}
	simRecovery.failingSince = time.Now().Add(-time.Minute)
	phone.view.State = "active"
	round()
	if len(*calls) != 0 {
		t.Fatal("acted during a call:", *calls)
	}
	phone.view.State = "idle"
	round()
	round()
	round()
	if len(*calls) != 1 || !strings.HasPrefix((*calls)[0], "POST /api/devices/"+configuredDevice()+"/actions/reboot") {
		t.Fatal("want one restart, got", *calls)
	}
	if diagnosticCache.noQCSQ {
		t.Fatal("a missing SIM must not disable the QCSQ signal query")
	}
	t.Setenv("VOICE_WEB_SIM_RECOVERY", "off")
	resetSIMRecovery()
	simRecovery.failingSince = time.Now().Add(-time.Minute)
	round()
	if len(*calls) != 1 {
		t.Fatal("acted although switched off:", *calls)
	}
}

func TestNewCardLeavesDefaultFlightMode(t *testing.T) {
	for name, c := range map[string]struct {
		cfun, policy string
		want         int // management calls
		patched      bool
	}{
		"new card":           {"+CFUN: 4", `{"airplane_enabled":true,"source":"auto"}`, 2, true},
		"user chose flight":  {"+CFUN: 4", `{"airplane_enabled":true,"source":"user"}`, 1, false},
		"radio still coming": {"+CFUN: 4", `{"airplane_enabled":false,"source":"auto"}`, 1, false},
		"searching":          {"+CFUN: 1", `{"airplane_enabled":true,"source":"auto"}`, 0, false},
	} {
		t.Run(name, func(t *testing.T) {
			calls := fakeHideck(t, c.policy)
			phoneAT = func(_, command string) (string, error) {
				switch command {
				case "AT+CFUN?":
					return c.cfun, nil
				case "AT+QCCID":
					return "+QCCID: 8986000000000000000F", nil
				}
				return "", errors.New("unexpected " + command)
			}
			recoverSIM(time.Now(), "就绪", "未注册")
			if len(*calls) != c.want {
				t.Fatal(*calls)
			}
			if c.patched && !(strings.HasPrefix((*calls)[1], "PATCH /api/devices/") && strings.HasSuffix((*calls)[1], `/flight-mode {"enabled":false}`)) {
				t.Fatal(*calls)
			}
			if c.want > 0 && !strings.HasPrefix((*calls)[0], "GET /api/cards/8986000000000000000/policy") {
				t.Fatal("card id not normalized")
			}
		})
	}
}
