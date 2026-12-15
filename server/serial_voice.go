package main

import (
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// Serial voice: some Quectel modules can carry call audio over a USB serial
// interface instead of the USB sound card (AT+QPCMV=1,0). Both directions share
// one tty as 8 kHz, 16-bit little-endian, mono PCM. On the EC20 tested here the
// USB sound card path stalls on a fixed schedule; the serial path did not.
//
// The module paces the call: every frame it sends lets one frame go back, plus a
// small lead, so the uplink follows the module's clock rather than the host's.
//
// At times the module hands its audio over in whole USB transfers (4 KiB, a
// quarter second) instead of frame by frame. Frame-for-frame pacing then stalls
// the phone's audio for a quarter second and asks for a dozen frames at once;
// on 12-15 half of one call's uplink went out as silence. Deliveries of
// serialBatchFrames or more switch the pump to steady pacing: a 20 ms tick feeds
// the module up to one batch ahead of its credits, and the phone gets the batch
// at the pace it was spoken. Frame-by-frame delivery is paced as before.

const (
	serialFrameBytes = 320 // 20 ms
	serialLeadFrames = 4   // uplink written ahead of the module's downlink
	serialSinkFrames = 50  // downlink queued for a slow listener (1 s)
	serialUpFrames   = 3   // uplink queued from the listener (blocking write)

	serialFrame       = 20 * time.Millisecond
	serialBatchFrames = 6                      // 120 ms: above scheduling jitter, below one 4 KiB transfer (12.8 frames)
	serialBatchWindow = 5 * time.Millisecond   // reads this close together are one delivery
	serialBatchMax    = 20                     // 400 ms: the most the uplink runs ahead of the credits
	serialUpWait      = 20 * time.Millisecond  // how long credits wait for a listener that is writing
	serialUpIdle      = 100 * time.Millisecond // a listener that wrote nothing for this long is idle
)

// serialBatchHold is how long steady pacing outlasts the last batch.
var serialBatchHold = 10 * time.Second

var errSerialClosed = errors.New("串口语音已关闭")

func serialVoiceMode() bool {
	return strings.EqualFold(envOrDefault("VOICE_WEB_AUDIO_MODE", "alsa"), "serial")
}

// USB interface paths such as 1-10:1.1 or 2-1.4:1.1; never a tty name, which
// changes when the module re-enumerates.
var usbInterfacePath = regexp.MustCompile(`^[0-9]+-[0-9]+(\.[0-9]+)*:[0-9]+\.[0-9]+$`)

// serialVoiceTTY finds the tty that belongs to one USB interface.
func serialVoiceTTY(ttyRoot, iface string) (string, error) {
	iface = strings.TrimSpace(iface)
	if !usbInterfacePath.MatchString(iface) {
		return "", errors.New("VOICE_WEB_SERIAL_INTERFACE 须为 USB 接口路径，例如 1-10:1.1")
	}
	entries, _ := filepath.Glob(filepath.Join(ttyRoot, "ttyUSB*"))
	found := []string{}
	for _, entry := range entries {
		target, err := filepath.EvalSymlinks(filepath.Join(entry, "device"))
		if err != nil {
			continue
		}
		if filepath.Base(filepath.Dir(target)) == iface {
			found = append(found, filepath.Base(entry))
		}
	}
	if len(found) != 1 {
		return "", fmt.Errorf("USB 接口 %s 下找到 %d 个串口", iface, len(found))
	}
	return filepath.Join("/dev", found[0]), nil
}

// The voice interface must sit on a Quectel module; a moved cable must not
// send call audio into some other serial device.
func serialVoiceVendor(usbRoot, iface string) error {
	device := strings.SplitN(strings.TrimSpace(iface), ":", 2)[0]
	b, err := os.ReadFile(filepath.Join(usbRoot, device, "idVendor"))
	if err != nil {
		return fmt.Errorf("读不到 USB 设备 %s 的厂商号", device)
	}
	if strings.TrimSpace(string(b)) != "2c7c" {
		return fmt.Errorf("USB 设备 %s 不是移远模块", device)
	}
	return nil
}

var openSerialVoice = func() (io.ReadWriteCloser, error) {
	iface := os.Getenv("VOICE_WEB_SERIAL_INTERFACE")
	if err := serialVoiceVendor("/sys/bus/usb/devices", iface); err != nil {
		return nil, err
	}
	path, err := serialVoiceTTY("/sys/class/tty", iface)
	if err != nil {
		return nil, err
	}
	return openRawTTY(path)
}

var pcmvState = regexp.MustCompile(`\+QPCMV:\s*(\d+)\s*,\s*(\d+)`)

// serialPCMVState reports what a query answer says: known is false when the
// answer carries no +QPCMV line at all. HiDeck treats +QPCMV lines as
// unsolicited reports and strips them from AT answers, so through HiDeck the
// state can only be set, not read back.
func serialPCMVState(response string) (ready, known bool) {
	m := pcmvState.FindStringSubmatch(response)
	if m == nil {
		return false, false
	}
	return m[1] == "1" && m[2] == "0", true
}

// ensureSerialVoice routes call audio to the serial interface. The setting is
// lost when the module powers off and HiDeck puts the sound card back (1,2)
// whenever it reconnects to the module, so it is set before and after every
// call. The firmware refuses to switch from the sound card straight to serial;
// it has to pass through 0. When the state cannot be read back, the module's
// OK to the final switch is the confirmation.
func ensureSerialVoice() error {
	s, err := phoneAT("", "AT+QPCMV?")
	if err != nil {
		return err
	}
	if ready, _ := serialPCMVState(s); ready {
		return nil
	}
	if _, err = phoneAT("", "AT+QPCMV=0"); err != nil {
		return err
	}
	if _, err = phoneAT("", "AT+QPCMV=1,0"); err != nil {
		return err
	}
	if s, err = phoneAT("", "AT+QPCMV?"); err != nil {
		return err
	}
	if ready, known := serialPCMVState(s); known && !ready {
		return errors.New("模块未切到串口语音")
	}
	log.Print("模块通话声音已切到串口")
	return nil
}

// serialPrepareRetry is how long prepareCall waits before its second try: a
// call that has only just ended can still hold the voice route.
var serialPrepareRetry = time.Second

func prepareSerialVoice() error {
	err := ensureSerialVoice()
	if err == nil {
		return nil
	}
	log.Printf("串口语音切换失败，稍后重试: %v", err)
	time.Sleep(serialPrepareRetry)
	if err = ensureSerialVoice(); err != nil {
		log.Printf("串口语音设置未就绪: %v", err)
	}
	return err
}

var serialSession struct {
	sync.Mutex
	pump *serialPump
}

func currentSerialPump() *serialPump {
	serialSession.Lock()
	defer serialSession.Unlock()
	return serialSession.pump
}

// serialRoute replaces module-route.sh in serial mode: "stop" closes the
// call's pump; "start" opens the tty for this call. The pump stays up for the
// whole call, so a client that reconnects does not leave the module without a
// reader. The module itself is switched in prepareCall, before each call: just
// after a call ends it refuses to change the voice route.
func serialRoute(action string) error {
	switch action {
	case "start":
		serialSession.Lock()
		defer serialSession.Unlock()
		if serialSession.pump != nil {
			serialSession.pump.close()
			serialSession.pump = nil
		}
		port, err := openSerialVoice()
		if err != nil {
			log.Printf("串口语音打开失败: %v", err)
			return err
		}
		serialSession.pump = startSerialPump(port)
		log.Print("串口语音已打开")
		return nil
	case "stop":
		serialSession.Lock()
		pump := serialSession.pump
		serialSession.pump = nil
		serialSession.Unlock()
		if pump != nil {
			pump.close()
			log.Printf("串口语音已关闭: 下行帧=%d 上行帧=%d 静音帧=%d 丢弃下行=%d 成批=%d 最大一批=%d 等帧=%d", pump.framesIn.Load(), pump.framesOut.Load(), pump.silent.Load(), pump.dropped.Load(), pump.batches.Load(), pump.batchMax.Load(), pump.waited.Load())
		}
		return nil
	}
	return fmt.Errorf("未知的声音路由动作 %q", action)
}

type serialPump struct {
	port io.ReadWriteCloser
	wake chan struct{} // the module sent frames: credits for the writer
	up   chan []byte
	done chan struct{}
	once sync.Once
	hold time.Duration

	mu   sync.Mutex
	sink chan []byte
	err  error

	// slack is how far the uplink may run ahead of the credits: 0 while the
	// module delivers frame by frame, otherwise the largest recent batch.
	slack   atomic.Int64
	lastUp  atomic.Int64 // UnixNano of the listener's last queued frame
	writers atomic.Int32 // listener writes waiting for room

	framesIn, framesOut, silent, dropped atomic.Uint64
	batches, batchMax, waited            atomic.Uint64
}

func startSerialPump(port io.ReadWriteCloser) *serialPump {
	p := &serialPump{
		port: port,
		wake: make(chan struct{}, 1),
		up:   make(chan []byte, serialUpFrames),
		done: make(chan struct{}),
		hold: serialBatchHold,
	}
	p.wake <- struct{}{} // write the lead at once
	go p.readLoop()
	go p.writeLoop()
	return p
}

func (p *serialPump) readLoop() {
	buf := make([]byte, 4096)
	pending := make([]byte, 0, 2*len(buf))
	var deliveredAt, batchAt time.Time
	delivery := 0
	for {
		n, err := p.port.Read(buf)
		pending = append(pending, buf[:n]...)
		if frames := len(pending) / serialFrameBytes; frames > 0 {
			now := time.Now()
			if now.Sub(deliveredAt) > serialBatchWindow {
				delivery = 0
			}
			deliveredAt = now
			delivery += frames
			// Decide before handing out the frames, so the writer and the
			// listener already treat this delivery as a batch.
			p.noteDelivery(delivery, frames, now, &batchAt)
		}
		woke := false
		for len(pending) >= serialFrameBytes {
			frame := make([]byte, serialFrameBytes)
			copy(frame, pending)
			pending = append(pending[:0], pending[serialFrameBytes:]...)
			p.framesIn.Add(1)
			p.deliver(frame)
			woke = true
		}
		if woke {
			select {
			case p.wake <- struct{}{}:
			default:
			}
		}
		if err != nil {
			p.fail(fmt.Errorf("串口读取结束: %w", err))
			return
		}
	}
}

// noteDelivery switches steady pacing on when a delivery reaches batch size
// and off again once no batch has come for the hold time. Only readLoop calls it.
func (p *serialPump) noteDelivery(delivery, frames int, now time.Time, batchAt *time.Time) {
	old := p.slack.Load()
	if delivery < serialBatchFrames {
		if old > 0 && now.Sub(*batchAt) > p.hold {
			p.slack.Store(0)
			log.Print("串口语音恢复逐帧到达，按模块节拍收发")
		}
		return
	}
	*batchAt = now
	if delivery-frames < serialBatchFrames {
		p.batches.Add(1)
	}
	if uint64(delivery) > p.batchMax.Load() {
		p.batchMax.Store(uint64(delivery))
	}
	if s := min(int64(delivery), serialBatchMax); s > old {
		p.slack.Store(s)
		if old == 0 {
			log.Printf("串口语音成批到达（一次 %d 帧），上下行改为匀速", delivery)
		}
	}
}

func (p *serialPump) deliver(frame []byte) {
	p.mu.Lock()
	sink := p.sink
	p.mu.Unlock()
	if sink == nil {
		return
	}
	select {
	case sink <- frame:
	default:
		p.dropped.Add(1)
	}
}

func (p *serialPump) writeLoop() {
	silence := make([]byte, serialFrameBytes)
	tick := time.NewTicker(serialFrame)
	defer tick.Stop()
	var written uint64
	for {
		ticked := false
		select {
		case <-p.done:
			return
		case <-p.wake:
		case <-tick.C:
			ticked = true
		}
		// Every frame from the module lets one frame go back, plus the lead.
		// Between batches the tick keeps feeding the module, one frame at a
		// time and never more than slack frames ahead of the credits.
		target := serialLeadFrames + p.framesIn.Load()
		if s := uint64(p.slack.Load()); ticked && s > 0 && written >= target && written < target+s {
			target = written + 1
		}
		var deadline time.Time
		for written < target {
			if _, err := p.port.Write(p.nextUp(silence, &deadline)); err != nil {
				p.fail(fmt.Errorf("串口写入结束: %w", err))
				return
			}
			written++
			p.framesOut.Add(1)
		}
	}
}

// nextUp returns the listener's next frame, or silence. A listener that is
// writing gets until the deadline to deliver: after a batch the module takes
// many frames at once, and they must carry the phone's audio, not silence.
// The deadline is shared by one round of writes, so a stalled listener costs
// at most serialUpWait.
func (p *serialPump) nextUp(silence []byte, deadline *time.Time) []byte {
	select {
	case b := <-p.up:
		return b
	default:
	}
	if p.writers.Load() > 0 || time.Since(time.Unix(0, p.lastUp.Load())) < serialUpIdle {
		if deadline.IsZero() {
			*deadline = time.Now().Add(serialUpWait)
		}
		if wait := time.Until(*deadline); wait > 0 {
			timer := time.NewTimer(wait)
			defer timer.Stop()
			select {
			case b := <-p.up:
				p.waited.Add(1)
				return b
			case <-timer.C:
			case <-p.done:
			}
		}
	}
	p.silent.Add(1)
	return silence
}

func (p *serialPump) fail(err error) {
	p.once.Do(func() {
		p.mu.Lock()
		p.err = err
		p.sink = nil
		p.mu.Unlock()
		close(p.done)
		p.port.Close()
		if !errors.Is(err, errSerialClosed) {
			log.Printf("串口语音中断: %v", err)
		}
	})
}

func (p *serialPump) close() { p.fail(errSerialClosed) }

func (p *serialPump) failure() error {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.err == nil {
		return errSerialClosed
	}
	return p.err
}

// serialListener is one audio client's view of the call: Read yields the far
// end in 320-byte frames, Write queues microphone frames and blocks like a
// small device buffer would.
type serialListener struct {
	pump   *serialPump
	sink   chan []byte
	closed chan struct{}
	once   sync.Once
	cur    []byte
	due    time.Time // earliest hand-over of the next frame while pacing
}

func (p *serialPump) attach() (*serialListener, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	select {
	case <-p.done:
		if p.err == nil {
			return nil, errSerialClosed
		}
		return nil, p.err
	default:
	}
	for len(p.up) > 0 {
		<-p.up
	}
	l := &serialListener{pump: p, sink: make(chan []byte, serialSinkFrames), closed: make(chan struct{})}
	p.sink = l.sink
	return l, nil
}

func (l *serialListener) Read(b []byte) (int, error) {
	// A closed listener stops at once, even mid-frame or with frames queued.
	select {
	case <-l.closed:
		return 0, io.EOF
	default:
	}
	if len(l.cur) == 0 {
		select {
		case l.cur = <-l.sink:
		case <-l.closed:
			return 0, io.EOF
		case <-l.pump.done:
			return 0, io.EOF
		}
		if !l.pace() {
			l.cur = nil
			return 0, io.EOF
		}
	}
	n := copy(b, l.cur)
	l.cur = l.cur[n:]
	return n, nil
}

// pace hands a batch from the module on at the speed it was spoken, so the
// phone's playback buffer gets a steady stream instead of quarter-second bursts
// it would overflow. Frame-by-frame delivery passes straight through, and a
// backlog beyond the slack goes at once so the delay stays bounded. It reports
// false when the listener or the pump closed while it waited.
func (l *serialListener) pace() bool {
	now := time.Now()
	if s := l.pump.slack.Load(); s > 0 && int64(len(l.sink)) < s && now.Before(l.due) {
		timer := time.NewTimer(l.due.Sub(now))
		defer timer.Stop()
		select {
		case <-timer.C:
		case <-l.closed:
			return false
		case <-l.pump.done:
			return false
		}
		l.due = l.due.Add(serialFrame)
		return true
	}
	l.due = now.Add(serialFrame)
	return true
}

func (l *serialListener) Write(b []byte) (int, error) {
	// select picks at random among ready cases; check the end first so a write
	// after Close or after the port failed is never queued.
	select {
	case <-l.closed:
		return 0, io.ErrClosedPipe
	case <-l.pump.done:
		return 0, l.pump.failure()
	default:
	}
	frame := make([]byte, len(b))
	copy(frame, b)
	l.pump.writers.Add(1)
	defer l.pump.writers.Add(-1)
	select {
	case l.pump.up <- frame:
		l.pump.lastUp.Store(time.Now().UnixNano())
		return len(b), nil
	case <-l.closed:
		return 0, io.ErrClosedPipe
	case <-l.pump.done:
		return 0, l.pump.failure()
	}
}

func (l *serialListener) Close() error {
	l.once.Do(func() {
		close(l.closed)
		l.pump.mu.Lock()
		if l.pump.sink == l.sink {
			l.pump.sink = nil
		}
		l.pump.mu.Unlock()
	})
	return nil
}
