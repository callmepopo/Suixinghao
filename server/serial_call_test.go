package main

import (
	"bytes"
	"io"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

// Leftovers of an earlier call must not reach the phone, earn uplink credits, or
// shift the new call: on the EC20 they came as 4095+4095+1 bytes.
func TestSerialPumpDropsLeftovers(t *testing.T) {
	port := newFakeSerialPort()
	pump := startSerialPump(port)
	t.Cleanup(pump.close)
	old := speechLike(4096, 9000)[1:]
	for _, chunk := range [][]byte{old[:4095], old[4095:8190], old[8190:8191]} {
		port.feed(t, chunk)
	}
	if got := pump.begin(); got != 8191 {
		t.Fatalf("dropped %d bytes, want 8191", got)
	}
	listener := attachSerialListener(t, pump)
	audio := speechLike(10*serialFrameBytes/2, 9000)
	for start := 0; start < len(audio); start += serialFrameBytes {
		port.feed(t, audio[start:start+serialFrameBytes])
		checkSerialRead(t, beginSerialRead(listener, serialFrameBytes), audio[start:start+serialFrameBytes], nil)
	}
	if in, odd, fixed := pump.framesIn.Load(), pump.oddReads.Load(), pump.realigned.Load(); in != 10 || odd != 0 || fixed != 0 {
		t.Fatalf("in=%d odd=%d realigned=%d, want 10 untouched frames", in, odd, fixed)
	}
}

// Until the call connects, and again before it is hung up, the module gets no
// uplink. The phone keeps writing meanwhile and must be neither held up nor
// heard late.
func TestSerialPumpUplinkOnlyWhileTalking(t *testing.T) {
	port := newFakeSerialPort()
	pump := startSerialPump(port)
	t.Cleanup(pump.close)
	pump.begin()
	listener := attachSerialListener(t, pump)
	sent := make(chan byte, 256)
	go func() {
		for id := byte(1); ; id++ {
			if _, err := listener.Write(serialTestFrame(id)); err != nil {
				return
			}
			sent <- id
		}
	}()
	feed := func(frames int) {
		t.Helper()
		for range frames {
			port.feed(t, serialTestFrame(0xAA))
			time.Sleep(serialFrame)
		}
	}
	writes := func() [][]byte {
		port.mu.Lock()
		defer port.mu.Unlock()
		return slices.Clone(port.writes)
	}

	feed(10)
	if got := len(writes()); got != 0 {
		t.Fatalf("%d uplink frames before the call connected, want none", got)
	}
	if got := len(sent); got < 10 {
		t.Fatalf("the phone got rid of %d frames in 10 frame times", got)
	}
	if _, clean := pump.ending(); !clean {
		t.Fatal("a call without uplink must count as a clean end")
	}

	pump.speak()
	feed(5)
	talked := writes()
	if len(talked) < serialLeadFrames+4 {
		t.Fatalf("%d uplink frames after 5 frames of talk, want the lead and one per frame", len(talked))
	}
	if first := talked[0][0]; first < 10 {
		t.Fatalf("the first uplink frame is phone frame %d, spoken long before the call connected", first)
	}
	if _, clean := pump.ending(); clean {
		t.Fatal("a call ending in mid-talk must not count as clean")
	}

	pump.mute()
	time.Sleep(serialFrame)
	muted := len(writes())
	feed(int(serialPlayOut/serialFrame) + 2)
	if got := len(writes()); got != muted {
		t.Fatalf("%d uplink frames after muting, want none", got-muted)
	}
	if _, clean := pump.ending(); !clean {
		t.Fatal("the module had time to play out the uplink, the end must count as clean")
	}
	pump.noteStall(serialStall)
	if _, clean := pump.ending(); clean {
		t.Fatal("a call whose port stalled leaves more in the module than the pause covers")
	}
}

// fakeEC20 imitates the EC20 as measured on 12-25. From the dial command on it
// sends a frame every 20 ms and plays one uplink frame for each, holding up to
// 21. A call that ends with uplink audio inside leaves it deaf for deafFor: a
// call placed in that time fills the 21 frames and takes no more.
type fakeEC20 struct {
	deafFor time.Duration

	mu        sync.Mutex
	state     string // CLCC state digit, empty without a call
	deaf      bool
	deafUntil time.Time
	uplink    [][]byte
	heard     int // frames of the phone's voice the far end got in this call
	ports     []*ec20Port
	log       []string // AT commands and port events, without CLCC
	lastWrite time.Time
	hungUpAt  time.Time
}

type ec20Port struct {
	module *fakeEC20
	data   chan []byte
	closed chan struct{}
	once   sync.Once
}

func (port *ec20Port) Read(buf []byte) (int, error) {
	select {
	case <-port.closed:
		return 0, io.ErrClosedPipe
	case frame := <-port.data:
		return copy(buf, frame), nil
	}
}

func (port *ec20Port) Write(frame []byte) (int, error) {
	for {
		m := port.module
		m.mu.Lock()
		if m.state != "" && len(m.uplink) < 21 {
			m.uplink = append(m.uplink, bytes.Clone(frame))
			m.lastWrite = time.Now()
			m.mu.Unlock()
			return len(frame), nil
		}
		m.mu.Unlock()
		select {
		case <-port.closed:
			return 0, io.ErrClosedPipe
		case <-time.After(time.Millisecond):
		}
	}
}

func (port *ec20Port) Close() error {
	port.once.Do(func() {
		close(port.closed)
		port.module.note("close")
	})
	return nil
}

func (m *fakeEC20) note(event string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.log = append(m.log, event)
}

func (m *fakeEC20) open() (io.ReadWriteCloser, error) {
	port := &ec20Port{module: m, data: make(chan []byte, 64), closed: make(chan struct{})}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.ports = append(m.ports, port)
	m.log = append(m.log, "open")
	return port, nil
}

func (m *fakeEC20) step() {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.state == "" || m.state == "4" {
		return
	}
	select {
	case m.ports[len(m.ports)-1].data <- make([]byte, serialFrameBytes):
	default:
	}
	if !m.deaf && len(m.uplink) > 0 {
		if m.state == "0" && m.uplink[0][0] != 0 {
			m.heard++
		}
		m.uplink = m.uplink[1:]
	}
}

func (m *fakeEC20) set(state string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.change(state)
}

func (m *fakeEC20) change(state string) {
	switch {
	case state == "" && m.state != "":
		if len(m.uplink) > 0 {
			m.deafUntil = time.Now().Add(m.deafFor)
		}
		m.hungUpAt = time.Now()
	case m.state == "" && state != "":
		m.uplink, m.heard, m.deaf = nil, 0, time.Now().Before(m.deafUntil)
	}
	m.state = state
}

func (m *fakeEC20) at(_, command string) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if command == "AT+CLCC" {
		if m.state == "" {
			return "OK", nil
		}
		direction := "0"
		if m.state == "4" {
			direction = "1"
		}
		return "+CLCC: 1," + direction + "," + m.state + ",0,0", nil
	}
	switch {
	case strings.HasPrefix(command, "ATD"):
		m.log = append(m.log, "ATD")
		m.change("3")
	case command == "ATA":
		m.log = append(m.log, "ATA")
		m.change("0")
	case command == "ATH":
		m.log = append(m.log, "ATH")
		m.change("")
	}
	return "OK", nil
}

const ec20TestKey = "ec20-call-test"

// newEC20Phone runs the real call control and serial pump against a fake EC20,
// with a phone that talks whenever it can.
func newEC20Phone(t *testing.T) *fakeEC20 {
	t.Helper()
	t.Setenv("VOICE_WEB_AUDIO_MODE", "serial")
	m := &fakeEC20{deafFor: 900 * time.Millisecond}
	oldAT, oldOpen, oldFlag, oldGap := phoneAT, openSerialVoice, callFlag, serialRedialGap
	phoneAT, openSerialVoice, callFlag = m.at, m.open, filepath.Join(t.TempDir(), "call.active")
	serialRedialGap = time.Second
	sessions.Store(ec20TestKey, time.Now().Add(time.Minute))
	reset := func(owner string) {
		phone.Lock()
		phone.view, phone.owned, phone.ending, phone.run = phoneView{State: "idle"}, false, false, ""
		phone.owner, phone.audioOwner, phone.failures, phone.audioLost = "", owner, 0, time.Time{}
		phone.Unlock()
		serialSession.Lock()
		if serialSession.pump != nil {
			serialSession.pump.close()
		}
		serialSession.pump, serialSession.unclean = nil, time.Time{}
		serialSession.Unlock()
	}
	reset(ec20TestKey)
	stop, done := make(chan struct{}), sync.WaitGroup{}
	loop := func(every time.Duration, step func()) {
		done.Add(1)
		go func() {
			defer done.Done()
			tick := time.NewTicker(every)
			defer tick.Stop()
			for {
				select {
				case <-stop:
					return
				case <-tick.C:
					step()
				}
			}
		}()
	}
	loop(serialFrame, m.step)
	loop(10*time.Millisecond, func() { phone.Lock(); phone.tick(); phone.Unlock() })
	var spoken *serialPump
	loop(5*time.Millisecond, func() {
		if pump := currentSerialPump(); pump != nil && pump != spoken {
			if listener, err := pump.attach(); err == nil {
				spoken = pump
				go func() {
					for {
						if _, err := listener.Write(serialTestFrame(0x11)); err != nil {
							return
						}
					}
				}()
			}
		}
	})
	t.Cleanup(func() {
		close(stop)
		done.Wait()
		reset("")
		sessions.Delete(ec20TestKey)
		phoneAT, openSerialVoice, callFlag, serialRedialGap = oldAT, oldOpen, oldFlag, oldGap
	})
	return m
}

func (m *fakeEC20) post(action string) (int, string) {
	phone.Lock()
	id := phone.view.CallID
	phone.Unlock()
	r := httptest.NewRequest("POST", origin+"/voice-test/phone", strings.NewReader(`{"action":"`+action+`","number":"10086","call_id":"`+id+`"}`))
	r.Header.Set("Origin", origin)
	r.Header.Set("Authorization", "Bearer "+ec20TestKey)
	w := httptest.NewRecorder()
	phoneAction(w, r)
	return w.Code, strings.TrimSpace(w.Body.String())
}

func (m *fakeEC20) do(t *testing.T, action string) {
	t.Helper()
	if code, body := m.post(action); code != 200 {
		t.Fatalf("%s = %d %s", action, code, body)
	}
}

// talk connects the call and returns how much of the phone's voice the far end
// heard in 300 ms.
func (m *fakeEC20) talk() int {
	m.set("0")
	time.Sleep(300 * time.Millisecond)
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.heard
}

func (m *fakeEC20) events() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return slices.Clone(m.log)
}

// waitIdle waits until the service has noticed that the call is over.
func waitIdle(t *testing.T) {
	t.Helper()
	for deadline := time.Now().Add(serialTestTimeout); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		phone.Lock()
		idle := phone.view.State == "idle" && !phone.owned
		phone.Unlock()
		if idle {
			return
		}
	}
	t.Fatal("the call did not end")
}

const heardEnough = 8 // of the 15 frames in 300 ms, less connecting and the module's own delay

// After hanging up oneself the next call can go out at once and is heard: the
// uplink stopped early enough for the module to finish.
func TestSerialRedialAfterOwnHangup(t *testing.T) {
	m := newEC20Phone(t)
	for call := 1; call <= 3; call++ {
		began := time.Now()
		m.do(t, "dial")
		if took := time.Since(began); took > 250*time.Millisecond {
			t.Fatalf("call %d: dialing took %v, want no wait", call, took)
		}
		if heard := m.talk(); heard < heardEnough {
			t.Fatalf("call %d: the far end heard %d frames", call, heard)
		}
		m.do(t, "hangup")
		m.mu.Lock()
		silent := m.hungUpAt.Sub(m.lastWrite)
		m.mu.Unlock()
		if silent < serialPlayOut {
			t.Fatalf("call %d: hung up %v after the last uplink frame, want at least %v", call, silent, serialPlayOut)
		}
	}
	want := []string{"open", "ATD", "ATH", "close"}
	if got := m.events(); !slices.Equal(got, slices.Repeat(want, 3)) {
		t.Fatalf("events = %q, want %q for every call", got, want)
	}
}

// When the far end hangs up in mid-talk the module stays deaf for a while; the
// next dial must wait that out. Without the wait the far end hears nothing,
// which is what happened on 12-22 and 12-25.
func TestSerialRedialAfterFarEndHangup(t *testing.T) {
	for _, test := range []struct {
		name string
		gap  time.Duration
		want bool
	}{{"waits", time.Second, true}, {"without the wait", 0, false}} {
		t.Run(test.name, func(t *testing.T) {
			m := newEC20Phone(t)
			serialRedialGap = test.gap
			m.do(t, "dial")
			if heard := m.talk(); heard < heardEnough {
				t.Fatalf("first call: the far end heard %d frames", heard)
			}
			m.set("")
			m.do(t, "dial") // the service may not have noticed the end yet
			m.mu.Lock()
			waited := time.Since(m.hungUpAt)
			m.mu.Unlock()
			if test.want && waited < test.gap {
				t.Fatalf("dialed %v after the far end hung up, want at least %v", waited, test.gap)
			}
			if heard := m.talk(); (heard >= heardEnough) != test.want {
				t.Fatalf("second call: the far end heard %d frames", heard)
			}
			m.do(t, "hangup")
		})
	}
}

// A call nobody answers never gets any uplink, so redialing needs no wait,
// whoever ended it.
func TestSerialRedialAfterUnansweredCall(t *testing.T) {
	m := newEC20Phone(t)
	for _, end := range []func(){func() { m.do(t, "hangup") }, func() { m.set(""); waitIdle(t) }} {
		m.do(t, "dial")
		time.Sleep(150 * time.Millisecond) // rings
		m.mu.Lock()
		written := !m.lastWrite.IsZero()
		m.mu.Unlock()
		if written {
			t.Fatal("uplink audio went out before the call connected")
		}
		end()
		if wait := serialRedialWait(); wait > 0 {
			t.Fatalf("the next dial would wait %v after an unanswered call", wait)
		}
	}
	m.do(t, "dial")
	if heard := m.talk(); heard < heardEnough {
		t.Fatalf("the far end heard %d frames", heard)
	}
	m.do(t, "hangup")
}

// While a dial waits, the phone stays usable: hanging up cancels it and an
// incoming call takes precedence. Neither may place the call afterwards.
func TestSerialRedialWaitGivesWay(t *testing.T) {
	for _, test := range []struct {
		name, want string
		interrupt  func(m *fakeEC20)
	}{
		{"client leaves", "拨号已取消", func(*fakeEC20) { unbindAudio(ec20TestKey) }},
		{"incoming call", "设备已有通话", func(m *fakeEC20) { m.set("4") }},
	} {
		t.Run(test.name, func(t *testing.T) {
			m := newEC20Phone(t)
			serialRedialGap = 5 * time.Second
			serialSession.Lock()
			serialSession.unclean = time.Now()
			serialSession.Unlock()
			type reply struct {
				code int
				body string
			}
			answered := make(chan reply, 1)
			go func() { code, body := m.post("dial"); answered <- reply{code, body} }()
			select {
			case got := <-answered:
				t.Fatalf("dial returned %d %s without waiting", got.code, got.body)
			case <-time.After(150 * time.Millisecond):
			}
			test.interrupt(m)
			select {
			case got := <-answered:
				if got.code != 409 || got.body != test.want {
					t.Fatalf("dial = %d %s, want 409 %s", got.code, got.body, test.want)
				}
			case <-time.After(time.Second):
				t.Fatal("dial kept waiting")
			}
			if events := m.events(); slices.Contains(events, "ATD") {
				t.Fatalf("the call was placed all the same: %q", events)
			}
			m.set("")
		})
	}
}

// Answering opens the port first and never waits.
func TestSerialAnswerOpensPortFirst(t *testing.T) {
	m := newEC20Phone(t)
	m.set("4")
	for deadline := time.Now().Add(serialTestTimeout); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		if phone.snapshot().State == "ringing" {
			break
		}
	}
	m.do(t, "answer")
	if heard := m.talk(); heard < heardEnough {
		t.Fatalf("the caller heard %d frames", heard)
	}
	m.do(t, "hangup")
	if got, want := m.events(), []string{"open", "ATA", "ATH", "close"}; !slices.Equal(got, want) {
		t.Fatalf("events = %q, want %q", got, want)
	}
}

func TestPollIntervalWhileConnecting(t *testing.T) {
	for _, test := range []struct {
		mode, state string
		owned       bool
		failures    int
		want        time.Duration
	}{
		{"serial", "dialing", true, 0, connectPoll},
		{"serial", "ringing", true, 0, connectPoll}, // answered, not connected yet
		{"serial", "active", true, 0, time.Second},
		{"serial", "ringing", false, 0, time.Second},
		{"serial", "dialing", true, 1, time.Second}, // three quick failures must not end the call
		{"", "dialing", true, 0, time.Second},
	} {
		t.Setenv("VOICE_WEB_AUDIO_MODE", test.mode)
		p := &controller{view: phoneView{State: test.state}, owned: test.owned, failures: test.failures}
		if got := p.pollInterval(); got != test.want {
			t.Errorf("%+v: got %v", test, got)
		}
	}
}

// The sound card route is still released before hanging up.
func TestSoundCardHangupOrderUnchanged(t *testing.T) {
	t.Setenv("VOICE_WEB_AUDIO_MODE", "")
	p, cmd, _ := fakeController(t)
	p.owned, p.run = true, "test"
	p.terminate("x")
	if got, want := *cmd, []string{"media:off", "route:stop", "ATH"}; !slices.Equal(got, want) {
		t.Fatalf("got %q, want %q", got, want)
	}
}
