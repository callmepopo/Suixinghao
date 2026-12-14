package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func resetSIMOwners(t *testing.T) {
	t.Helper()
	clear := func() { smsSIMOwners.Range(func(k, _ any) bool { smsSIMOwners.Delete(k); return true }) }
	clear()
	t.Cleanup(clear)
}

func TestSMSVisibleKeepsOwnAndOrphanContacts(t *testing.T) {
	t.Setenv("VOICE_WEB_DEVICE_ID", "modem-a")
	resetSIMOwners(t)
	if !smsVisible("modem-a", "card-1") {
		t.Fatal("own device hidden")
	}
	if smsVisible("modem-b", "card-2") {
		t.Fatal("other device shown")
	}
	if !smsVisible("", "card-old") {
		t.Fatal("history of a card in no device must stay visible")
	}
	// A restarting module reports no device; the learned owner still applies,
	// including the padded form of the same card number.
	if smsVisible("", "card-2F") || smsVisible("", " card-2 ") {
		t.Fatal("other device's card leaked while its module was offline")
	}
	if !smsVisible("", "card-1") {
		t.Fatal("own card hidden while module offline")
	}
}

func TestScopeDeviceListKeepsOnlyConfiguredDevice(t *testing.T) {
	t.Setenv("VOICE_WEB_DEVICE_ID", "modem-a")
	got, err := scopeDeviceList([]byte(`{"device_limit":5,"devices":[{"id":"modem-b","name":"B","running":true},{"id":"modem-a","name":"A <&>","running":true}]}`))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Limit   int `json:"device_limit"`
		Devices []struct {
			ID, Name string
		} `json:"devices"`
	}
	if json.Unmarshal(got, &doc) != nil || doc.Limit != 5 || len(doc.Devices) != 1 || doc.Devices[0].ID != "modem-a" || doc.Devices[0].Name != "A <&>" {
		t.Fatalf("scoped list %s", got)
	}
	if strings.Contains(string(got), "\\u003c") {
		t.Fatal("names re-escaped")
	}
	got, err = scopeDeviceList([]byte(`{"devices":[{"id":"modem-b"}]}`))
	if err != nil || !strings.Contains(string(got), `"devices":[]`) {
		t.Fatalf("empty list %s %v", got, err)
	}
	if _, err = scopeDeviceList([]byte(`{"devices":{}}`)); err == nil {
		t.Fatal("malformed list accepted")
	}
}

func TestAppProxyScopesDevicesContactsAndSend(t *testing.T) {
	t.Setenv("VOICE_WEB_DEVICE_ID", "modem-a")
	resetSIMOwners(t)
	h, admin := appTestSetup(t)
	_, key := issueTestKey(t, h, admin)
	oldUp, oldConfig, oldClient := upstream, configPath, client
	t.Cleanup(func() { upstream = oldUp; configPath = oldConfig; client = oldClient })
	configPath = filepath.Join(t.TempDir(), "config.yaml")
	os.WriteFile(configPath, []byte("web:\n  password: test-signing-material\n"), 0600)
	var sent []string
	fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/api/devices":
			w.Write([]byte(`{"devices":[{"id":"modem-a","running":true},{"id":"modem-b","running":true}]}`))
		case "/api/sms/contacts":
			w.Write([]byte(`[{"peer":"p1","iccid":"card-1","device_id":"modem-a"},{"peer":"p2","iccid":"card-2","device_id":"modem-b"},{"peer":"p3","iccid":"card-old"}]`))
		case "/api/sms/send":
			b, _ := io.ReadAll(r.Body)
			sent = append(sent, string(b))
			w.Write([]byte(`{"parts_total":1}`))
		default:
			w.WriteHeader(404)
		}
	}))
	defer fake.Close()
	upstream = fake.URL
	client = fake.Client()
	client.Timeout = 5 * time.Second

	w := appTestRequest(h, "GET", "/voice-test/app/devices", key, "")
	if w.Code != 200 || !strings.Contains(w.Body.String(), "modem-a") || strings.Contains(w.Body.String(), "modem-b") {
		t.Fatalf("devices %d %s", w.Code, w.Body.String())
	}
	w = appTestRequest(h, "GET", "/voice-test/app/sms/contacts?limit=200", key, "")
	var peers []struct{ Peer string }
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &peers) != nil || len(peers) != 2 || peers[0].Peer != "p1" || peers[1].Peer != "p3" {
		t.Fatalf("contacts %d %s", w.Code, w.Body.String())
	}
	if w = appTestRequest(h, "POST", "/voice-test/app/sms/send", key, `{"device_id":"modem-b","phone":"10086","message":"x"}`); w.Code != 400 {
		t.Fatalf("other device send %d", w.Code)
	}
	if len(sent) != 0 {
		t.Fatal("rejected send reached HiDeck")
	}
	if w = appTestRequest(h, "POST", "/voice-test/app/sms/send", key, `{"phone":"10086","message":"x"}`); w.Code != 200 {
		t.Fatalf("send without device %d", w.Code)
	}
	if len(sent) != 1 || !strings.Contains(sent[0], `"device_id":"modem-a"`) {
		t.Fatalf("device not filled in: %v", sent)
	}
}
