package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// A module does not notice a SIM swapped while it is powered: it keeps answering
// AT+CPIN? with an error until it restarts. HiDeck reports that but does not act
// on it. It also puts every card it has not seen before in flight mode. This file
// handles both, so changing the SIM needs no manual restart. Re-plugging the
// module itself is recovered by HiDeck.

const (
	simUnreadableGrace = 45 * time.Second // longer than a card is busy after a restart
	simRetryInterval   = 10 * time.Second // sample faster while the card is unreadable
	flightRetry        = 2 * time.Minute
)

// An empty slot looks the same as an unread card, so keep trying, but rarely.
var simRestartBackoff = []time.Duration{2 * time.Minute, 5 * time.Minute, 10 * time.Minute, 30 * time.Minute}

type simAction int

const (
	simNothing simAction = iota
	simRestartModule
	simCheckFlightMode
)

type simRecoveryState struct {
	sync.Mutex
	failingSince time.Time
	restarts     int
	nextRestart  time.Time
	nextFlight   time.Time
}

var simRecovery simRecoveryState
var simRecoveryBusy atomic.Bool

// Replaced in tests.
var startSIMRecovery = func(f func()) { go f() }
var hideckManageClient = &http.Client{Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func simRecoveryEnabled() bool {
	switch strings.ToLower(strings.TrimSpace(os.Getenv("VOICE_WEB_SIM_RECOVERY"))) {
	case "off", "0", "false", "no":
		return false
	}
	return true
}

// observe takes one complete idle sampling round and says what to do about it.
func (s *simRecoveryState) observe(now time.Time, sim, network string) simAction {
	s.Lock()
	defer s.Unlock()
	if sim != "未就绪" {
		if !s.failingSince.IsZero() && sim == "就绪" {
			log.Printf("SIM 卡已能读到（此前 %.0f 秒读不到，自动重启模块 %d 次）", now.Sub(s.failingSince).Seconds(), s.restarts)
		}
		s.failingSince, s.nextRestart, s.restarts = time.Time{}, time.Time{}, 0
		// A card waiting for its PIN, or already registered, needs nothing.
		if sim == "就绪" && network == "未注册" && !now.Before(s.nextFlight) {
			return simCheckFlightMode
		}
		return simNothing
	}
	if s.failingSince.IsZero() {
		s.failingSince = now
		return simNothing
	}
	if now.Sub(s.failingSince) < simUnreadableGrace || now.Before(s.nextRestart) {
		return simNothing
	}
	s.nextRestart = now.Add(simRestartBackoff[min(s.restarts, len(simRestartBackoff)-1)])
	s.restarts++
	return simRestartModule
}

// Called with the controller lock held, after a round sampled while idle. The
// work itself runs outside that lock; without a usable SIM no call can start.
func recoverSIM(now time.Time, sim, network string) {
	if !simRecoveryEnabled() || simRecoveryBusy.Load() {
		return
	}
	var work func()
	switch simRecovery.observe(now, sim, network) {
	case simRestartModule:
		work = restartModuleForSIM
	case simCheckFlightMode:
		work = leaveNewCardFlightMode
	default:
		return
	}
	simRecoveryBusy.Store(true)
	startSIMRecovery(func() {
		defer simRecoveryBusy.Store(false)
		work()
	})
}

func restartModuleForSIM() {
	if phone.snapshot().State != "idle" {
		return
	}
	simRecovery.Lock()
	n, since := simRecovery.restarts, simRecovery.failingSince
	simRecovery.Unlock()
	log.Printf("SIM 卡已 %.0f 秒读不到，自动重启模块（第 %d 次）", time.Since(since).Seconds(), n)
	// HiDeck's own restart checks the module identity and then reconnects it.
	if _, err := hideckManage("POST", "/devices/"+url.PathEscape(configuredDevice())+"/actions/reboot", nil); err != nil {
		log.Printf("自动重启模块未成功: %v", err)
	}
}

var cfunPattern = regexp.MustCompile(`\+CFUN:\s*(\d+)`)
var iccidPattern = regexp.MustCompile(`\+QCCID:\s*([0-9A-Fa-f]{18,22})`)

// leaveNewCardFlightMode turns off the flight mode HiDeck gives a new card. A
// flight mode the user chose is stored with another source and is left alone.
func leaveNewCardFlightMode() {
	s, err := phoneAT("", "AT+CFUN?")
	if m := cfunPattern.FindStringSubmatch(s); err != nil || len(m) < 2 || m[1] == "1" {
		return
	}
	s, err = phoneAT("", "AT+QCCID")
	m := iccidPattern.FindStringSubmatch(s)
	if err != nil || len(m) < 2 {
		return
	}
	body, err := hideckManage("GET", "/cards/"+strings.TrimRight(m[1], "Ff")+"/policy", nil)
	var policy struct {
		Airplane bool   `json:"airplane_enabled"`
		Source   string `json:"source"`
	}
	if err != nil || json.Unmarshal(body, &policy) != nil || !policy.Airplane || policy.Source != "auto" {
		return
	}
	simRecovery.Lock()
	simRecovery.nextFlight = time.Now().Add(flightRetry)
	simRecovery.Unlock()
	if _, err = hideckManage("PATCH", "/devices/"+url.PathEscape(configuredDevice())+"/flight-mode", map[string]bool{"enabled": false}); err != nil {
		log.Printf("新 SIM 卡的飞行模式未能自动关闭: %v", err)
		return
	}
	log.Print("检测到新 SIM 卡，已自动关闭它默认的飞行模式")
}

// Errors never carry the path or body, which can identify the card.
func hideckManage(method, path string, body any) ([]byte, error) {
	token, err := backendToken()
	if err != nil {
		return nil, err
	}
	var payload []byte
	if body != nil {
		payload, _ = json.Marshal(body)
	}
	q, err := http.NewRequestWithContext(context.Background(), method, upstream+"/api"+path, bytes.NewReader(payload))
	if err != nil {
		return nil, errors.New("请求无效")
	}
	q.Header.Set("Authorization", token)
	q.Header.Set("Content-Type", "application/json")
	r, err := hideckManageClient.Do(q)
	if err != nil {
		return nil, errors.New("HiDeck 暂不可用")
	}
	defer r.Body.Close()
	b, err := io.ReadAll(io.LimitReader(r.Body, 32768))
	if err != nil || r.StatusCode != 200 {
		return nil, errors.New("HiDeck 返回 " + r.Status)
	}
	return b, nil
}
