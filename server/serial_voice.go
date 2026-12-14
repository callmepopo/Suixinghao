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

const (
	serialFrameBytes = 320 // 20 ms
	serialLeadFrames = 4   // uplink written ahead of the module's downlink
	serialSinkFrames = 50  // downlink queued for a slow listener (1 s)
	serialUpFrames   = 3   // uplink queued from the listener (blocking write)
)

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
			log.Printf("串口语音已关闭: 下行帧=%d 上行帧=%d 静音帧=%d 丢弃下行=%d", pump.framesIn.Load(), pump.framesOut.Load(), pump.silent.Load(), pump.dropped.Load())
		}
		return nil
	}
	return fmt.Errorf("未知的声音路由动作 %q", action)
}

type serialPump struct {
	port   io.ReadWriteCloser
	credit chan struct{}
	up     chan []byte
	done   chan struct{}
	once   sync.Once

	mu   sync.Mutex
	sink chan []byte
	err  error

	framesIn, framesOut, silent, dropped atomic.Uint64
}

func startSerialPump(port io.ReadWriteCloser) *serialPump {
	p := &serialPump{
		port:   port,
		credit: make(chan struct{}, serialSinkFrames),
		up:     make(chan []byte, serialUpFrames),
		done:   make(chan struct{}),
	}
	for i := 0; i < serialLeadFrames; i++ {
		p.credit <- struct{}{}
	}
	go p.readLoop()
	go p.writeLoop()
	return p
}

func (p *serialPump) readLoop() {
	buf := make([]byte, 4096)
	pending := make([]byte, 0, 2*len(buf))
	for {
		n, err := p.port.Read(buf)
		pending = append(pending, buf[:n]...)
		for len(pending) >= serialFrameBytes {
			frame := make([]byte, serialFrameBytes)
			copy(frame, pending)
			pending = append(pending[:0], pending[serialFrameBytes:]...)
			p.framesIn.Add(1)
			p.deliver(frame)
			select {
			case p.credit <- struct{}{}:
			default:
			}
		}
		if err != nil {
			p.fail(fmt.Errorf("串口读取结束: %w", err))
			return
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
	for {
		select {
		case <-p.done:
			return
		case <-p.credit:
		}
		b := silence
		select {
		case b = <-p.up:
		default:
			p.silent.Add(1)
		}
		if _, err := p.port.Write(b); err != nil {
			p.fail(fmt.Errorf("串口写入结束: %w", err))
			return
		}
		p.framesOut.Add(1)
	}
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
	}
	n := copy(b, l.cur)
	l.cur = l.cur[n:]
	return n, nil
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
	select {
	case l.pump.up <- frame:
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
