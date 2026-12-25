package main

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const retryCallID = "0123456789abcdef0123456789abcdef"

// retrySetup registers one phone per token, makes the call ring and shortens
// the waits between attempts.
func retrySetup(t *testing.T, tokens ...string) {
	t.Helper()
	h, admin := appTestSetup(t)
	t.Setenv("VOICE_WEB_VOIP_TOKENS_FILE", filepath.Join(t.TempDir(), "tokens.json"))
	for _, token := range tokens {
		_, key := issueTestKey(t, h, admin)
		if got := appTestRequest(h, "POST", "/voice-test/app/voip-token", key, `{"token":"`+token+`","environment":"production"}`).Code; got != 204 {
			t.Fatalf("register: %d", got)
		}
	}
	credential := filepath.Join(t.TempDir(), "credential")
	if err := os.WriteFile(credential, []byte("sxr_"+strings.Repeat("1", 64)), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("VOICE_WEB_PUSH_RELAY_KEY_FILE", credential)
	t.Setenv("VOICE_WEB_PUSH_RELAY_URL", "https://relay.example.org/push-relay/v1/push")
	oldClient, oldDelays, oldTimeout := relayHTTPClient, voipRetryDelays, voipAttemptTimeout
	voipRetryDelays = []time.Duration{10 * time.Millisecond, 20 * time.Millisecond}
	phone.Lock()
	oldView := phone.view
	phone.Unlock()
	setCall("ringing", retryCallID)
	t.Cleanup(func() {
		relayHTTPClient, voipRetryDelays, voipAttemptTimeout = oldClient, oldDelays, oldTimeout
		phone.Lock()
		phone.view = oldView
		phone.publish()
		phone.Unlock()
	})
}

func setCall(state, id string) {
	phone.Lock()
	defer phone.Unlock()
	phone.view = phoneView{State: state, CallID: id, Available: true}
	phone.publish()
}

func relayAnswer(status int, body string) (*http.Response, error) {
	return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(body)), Header: make(http.Header)}, nil
}

func TestIncomingPushRetries(t *testing.T) {
	const ok = `{"apns_status":200}`
	type step func() (*http.Response, error)
	answer := func(status int, body string) step {
		return func() (*http.Response, error) { return relayAnswer(status, body) }
	}
	lost := func() (*http.Response, error) { return nil, errors.New("timeout") }
	ended := func() (*http.Response, error) { setCall("idle", ""); return nil, errors.New("timeout") }
	next := func() (*http.Response, error) { setCall("ringing", "another-call"); return nil, errors.New("timeout") }
	for _, test := range []struct {
		name  string
		steps []step // the last one repeats
		want  int
		kept  int
	}{
		{"delivered at once", []step{answer(200, ok)}, 1, 1},
		{"network failure then delivered", []step{lost, answer(200, ok)}, 2, 1},
		{"earlier attempt in progress", []step{lost, answer(409, ""), answer(200, ok)}, 3, 1},
		{"proxy error page", []step{answer(502, "<html>"), answer(522, ""), answer(200, ok)}, 3, 1},
		{"apple unavailable", []step{answer(502, `{"apns_status":0,"reason":"ProviderUnavailable"}`), answer(200, ok)}, 2, 1},
		{"gives up", []step{lost}, 3, 1},
		{"not authorized", []step{answer(401, "")}, 1, 1},
		{"rejected for good", []step{answer(502, `{"apns_status":403,"reason":"InvalidProviderToken"}`)}, 1, 1},
		{"phone gone", []step{answer(502, `{"apns_status":410,"reason":"Unregistered"}`)}, 1, 0},
		{"call ended", []step{ended}, 1, 1},
		{"another call", []step{next}, 1, 1},
	} {
		t.Run(test.name, func(t *testing.T) {
			retrySetup(t, strings.Repeat("ab", 32))
			requests := 0
			relayHTTPClient = &http.Client{Transport: relayRoundTripper(func(*http.Request) (*http.Response, error) {
				requests++
				return test.steps[min(requests, len(test.steps))-1]()
			})}
			sendIncomingPushes(context.Background(), retryCallID)
			if requests != test.want {
				t.Errorf("attempts = %d, want %d", requests, test.want)
			}
			if devices, err := loadVoIPDevices(); err != nil || len(devices) != test.kept {
				t.Errorf("registered phones = %d, %v, want %d", len(devices), err, test.kept)
			}
		})
	}
}

func TestIncomingPushConfigurationErrorIsNotRetried(t *testing.T) {
	retrySetup(t, strings.Repeat("ab", 32))
	t.Setenv("VOICE_WEB_PUSH_RELAY_URL", "http://relay.example.org/")
	voipRetryDelays = []time.Duration{time.Minute}
	done := make(chan struct{})
	go func() { sendIncomingPushes(context.Background(), retryCallID); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatal("configuration error was retried")
	}
}

// The real relay behind a real connection: the first answer never arrives.
func TestIncomingPushRetryRingsOnce(t *testing.T) {
	for _, test := range []struct {
		name      string
		sendFirst bool // Apple took the first push; only the answer was lost
	}{{"answer lost", true}, {"request stuck", false}} {
		t.Run(test.name, func(t *testing.T) {
			retrySetup(t, strings.Repeat("ab", 32))
			voipAttemptTimeout = 300 * time.Millisecond
			voipRetryDelays = []time.Duration{50 * time.Millisecond, 50 * time.Millisecond}
			relay, _, rings := relayFixture()
			var requests atomic.Int32
			server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if requests.Add(1) > 1 {
					relay.ServeHTTP(w, r)
					return
				}
				if test.sendFirst {
					relay.ServeHTTP(httptest.NewRecorder(), r)
				} else {
					_, _ = io.Copy(io.Discard, r.Body)
				}
				<-r.Context().Done()
			}))
			defer server.Close()
			t.Setenv("VOICE_WEB_PUSH_RELAY_URL", server.URL+"/push-relay/v1/push")
			relayHTTPClient = server.Client()
			sendIncomingPushes(context.Background(), retryCallID)
			if requests.Load() != 2 || *rings != 1 {
				t.Fatalf("requests = %d, rings = %d, want 2 and 1", requests.Load(), *rings)
			}
		})
	}
}

func TestIncomingPushFailingPhoneDoesNotDelayOthers(t *testing.T) {
	bad, good := strings.Repeat("ab", 32), strings.Repeat("cd", 32)
	retrySetup(t, bad, good)
	delivered := make(chan struct{})
	var once sync.Once
	relayHTTPClient = &http.Client{Transport: relayRoundTripper(func(r *http.Request) (*http.Response, error) {
		body, _ := io.ReadAll(r.Body)
		if strings.Contains(string(body), good) {
			once.Do(func() { close(delivered) })
			return relayAnswer(200, `{"apns_status":200}`)
		}
		// The bad phone is registered first and hangs until the good one is served.
		select {
		case <-delivered:
		case <-time.After(3 * time.Second):
			t.Error("a failing phone delayed the other one")
		}
		return nil, errors.New("timeout")
	})}
	sendIncomingPushes(context.Background(), retryCallID)
	select {
	case <-delivered:
	default:
		t.Fatal("second phone got no push")
	}
}
