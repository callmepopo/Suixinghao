package main

import (
	"errors"
	"fmt"
	"io"
	"log"
	"math"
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
// Two traits of the EC20, measured on 12-25, shape how a call starts and ends.
//
// It sends from about 0.2 s after the dial command, whether or not anyone reads.
// A port opened later finds a backlog, and answering that frame for frame fills
// the module's uplink buffer for the rest of the call: the far end hears the
// phone up to a second late, and the port takes no data for 0.2-0.4 s at a time.
// So the port is opened before the dial or answer command, what an earlier call
// left in it is dropped (begin), and the uplink starts once the call connects
// (speak).
//
// A call that ends while the uplink is running leaves the module's voice path
// stuck for about 10 s. The next call placed in that time connects, but the far
// end hears nothing for all of it. Hanging up therefore stops the uplink first
// and lets the module play out what it holds (mute). When the far end hangs up
// first there is no time for that, and the next dial waits (serialRedialWait).
//
// Should the port stall all the same, its write runs behind a queue: credits
// take the phone's frames on time, and the queue catches up when the port takes
// data again. With the write inline, half of one call's uplink went out as
// silence.
//
// The module may also hand its audio over in batches (seen at call start). A gap
// of serialBatchGap or more switches the pump to steady pacing: a 20 ms tick
// feeds the module up to one gap's worth of frames ahead of its credits, and the
// phone gets each batch at the pace it was spoken. Frame-by-frame delivery is
// paced as before.
//
// A backlog can also overrun the tty buffer, which holds an odd 4095 bytes; the
// rest of the downlink is then shifted by one byte, and every sample is heard as
// loud noise. serialSkew tells from the audio itself; the read loop mutes a
// suspect frame and drops one byte once a second one follows.

const (
	serialFrameBytes = 320 // 20 ms
	serialLeadFrames = 4   // uplink written ahead of the module's downlink
	serialSinkFrames = 50  // downlink queued for a slow listener (1 s)
	serialUpFrames   = 3   // uplink queued from the listener (blocking write)
	serialOutFrames  = 50  // credited uplink queued for a stalled port (1 s)

	serialFrame    = 20 * time.Millisecond
	serialBatchGap = 100 * time.Millisecond // longer than the lead covers; frame-by-frame gaps are about 20 ms
	serialBatchMax = 16                     // 320 ms: the most the uplink runs ahead of the credits
	serialUpWait   = 20 * time.Millisecond  // how long credits wait for a listener that is writing
	serialUpIdle   = 100 * time.Millisecond // a listener that wrote nothing for this long is idle
	serialStall    = 60 * time.Millisecond  // a port write this slow counts as a stall

	serialQuiet    = 50 * time.Millisecond  // no data for this long: leftovers are out, or the call is over
	serialQuietMax = 300 * time.Millisecond // give up waiting for quiet
	serialPlayOut  = 250 * time.Millisecond // uplink silence before a call ends that leaves the module clean
)

// serialRedialGap is how long after an unclean end the module's voice path works
// again: calls 10 s later could still fail, none did from 11 s on. It has little
// room to grow: the App gives up on a call that is not set up within 15 s.
var serialRedialGap = 12 * time.Second

// serialBatchHold is how long steady pacing outlasts the last batch gap.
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

// serialVoiceInterface returns the USB interface that carries call audio. Unless
// one is configured, it is interface 1 (the NMEA port) of the only 2c7c:0125
// module on this host. A converted QDC507 has the same USB ID but no serial
// voice; its product name tells it apart. With several candidates it refuses to
// guess: call audio must not go to another module.
func serialVoiceInterface(usbRoot, configured string) (string, error) {
	configured = strings.TrimSpace(configured)
	if configured != "" && !strings.EqualFold(configured, "auto") {
		return configured, nil
	}
	attr := func(device, name string) string {
		b, _ := os.ReadFile(filepath.Join(device, name))
		return strings.TrimSpace(string(b))
	}
	devices, _ := filepath.Glob(filepath.Join(usbRoot, "*"))
	found := []string{}
	for _, device := range devices {
		if attr(device, "idVendor") != "2c7c" || attr(device, "idProduct") != "0125" {
			continue
		}
		if product := attr(device, "product"); product == "" || strings.EqualFold(product, "Baiwang") {
			continue
		}
		found = append(found, filepath.Base(device))
	}
	switch len(found) {
	case 0:
		return "", errors.New("没有找到支持串口语音的模块（USB 2c7c:0125，不含 QDC507）")
	case 1:
		return found[0] + ":1.1", nil
	}
	return "", fmt.Errorf("找到 %d 台可用模块（%s），请用 VOICE_WEB_SERIAL_INTERFACE 指定一台", len(found), strings.Join(found, "、"))
}

// locateSerialVoice looks the port up afresh each time, so moving the module to
// another USB port or a re-enumeration needs no configuration change.
func locateSerialVoice(usbRoot, ttyRoot string) (iface, path string, err error) {
	if iface, err = serialVoiceInterface(usbRoot, os.Getenv("VOICE_WEB_SERIAL_INTERFACE")); err != nil {
		return "", "", err
	}
	if err = serialVoiceVendor(usbRoot, iface); err != nil {
		return "", "", err
	}
	path, err = serialVoiceTTY(ttyRoot, iface)
	return iface, path, err
}

const (
	sysfsUSB = "/sys/bus/usb/devices"
	sysfsTTY = "/sys/class/tty"
)

// logSerialVoicePort shows at startup which port calls will use; it opens nothing.
func logSerialVoicePort() {
	if iface, path, err := locateSerialVoice(sysfsUSB, sysfsTTY); err != nil {
		log.Printf("串口语音声音口暂不可用（每通电话会重新查找）: %v", err)
	} else {
		log.Printf("串口语音声音口: %s %s", iface, path)
	}
}

var openSerialVoice = func() (io.ReadWriteCloser, error) {
	iface, path, err := locateSerialVoice(sysfsUSB, sysfsTTY)
	if err != nil {
		return nil, err
	}
	log.Printf("串口语音声音口: %s %s", iface, path)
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
	pump    *serialPump
	unclean time.Time // when the last call ended with its uplink still running
}

// serialRedialWait is how much longer a dial has to wait; not positive if it can
// go ahead.
func serialRedialWait() time.Duration {
	serialSession.Lock()
	defer serialSession.Unlock()
	if serialSession.unclean.IsZero() {
		return 0
	}
	return serialRedialGap - time.Since(serialSession.unclean)
}

func currentSerialPump() *serialPump {
	serialSession.Lock()
	defer serialSession.Unlock()
	return serialSession.pump
}

// speakSerialVoice and muteSerialVoice switch the uplink of the current call, if
// its audio runs over the serial port.
func speakSerialVoice() {
	if pump := currentSerialPump(); pump != nil {
		pump.speak()
	}
}

func muteSerialVoice() {
	if pump := currentSerialPump(); pump != nil {
		pump.mute()
	}
}

// serialRoute replaces module-route.sh in serial mode. "open" opens the tty ahead
// of the dial or answer command; "start" keeps that port, or opens one if it has
// failed meanwhile; "stop" closes it after the call. The pump stays up for the
// whole call, so a client that reconnects does not leave the module without a
// reader. The module itself is switched in prepareCall, before each call: just
// after a call ends it refuses to change the voice route.
func serialRoute(action string) error {
	switch action {
	case "open", "start":
		serialSession.Lock()
		defer serialSession.Unlock()
		if old := serialSession.pump; old != nil {
			if action == "start" && old.alive() {
				return nil
			}
			old.close()
			serialSession.pump = nil
		}
		port, err := openSerialVoice()
		if err != nil {
			log.Printf("串口语音打开失败: %v", err)
			return err
		}
		pump := startSerialPump(port)
		stale := pump.begin()
		serialSession.pump = pump
		log.Printf("串口语音已打开: 清掉旧声音 %d 字节", stale)
		if since := time.Since(serialSession.unclean); since < serialRedialGap {
			log.Printf("上一通 %.1f 秒前结束时还在送声音，这一通对方可能听不到", since.Seconds())
		}
		return nil
	case "stop":
		serialSession.Lock()
		pump := serialSession.pump
		serialSession.pump = nil
		serialSession.Unlock()
		if pump == nil {
			return nil
		}
		pump.waitQuiet()
		end, clean := pump.ending()
		if !clean {
			serialSession.Lock()
			serialSession.unclean = end
			serialSession.Unlock()
		}
		pump.close()
		log.Printf("串口语音已关闭: 下行帧=%d 上行帧=%d 静音帧=%d 丢弃下行=%d 成批=%d 最长间隔=%dms 等帧=%d 写入卡顿=%d 最长卡顿=%dms 对齐=%d 对齐静音帧=%d 奇数到货=%d 收尾正常=%t", pump.framesIn.Load(), pump.framesOut.Load(), pump.silent.Load(), pump.dropped.Load(), pump.batches.Load(), pump.gapMax.Load(), pump.waited.Load(), pump.stalls.Load(), pump.stallMax.Load(), pump.realigned.Load(), pump.muted.Load(), pump.oddReads.Load(), clean)
		return nil
	}
	return fmt.Errorf("未知的声音路由动作 %q", action)
}

type serialPump struct {
	port io.ReadWriteCloser
	wake chan struct{} // the module sent frames: credits for the writer
	up   chan []byte
	out  chan []byte // credited uplink on its way to the port
	done chan struct{}
	once sync.Once
	hold time.Duration

	mu   sync.Mutex
	sink chan []byte
	err  error

	// slack is how far the uplink may run ahead of the credits: 0 while the
	// module delivers frame by frame, otherwise the longest recent gap in frames.
	slack   atomic.Int64
	lastUp  atomic.Int64 // UnixNano of the listener's last queued frame
	writers atomic.Int32 // listener writes waiting for room

	live atomic.Bool // the call's audio has begun; until then input is dropped
	talk atomic.Bool // the uplink is on: connected and not hanging up

	lastIn, lastOut atomic.Int64 // UnixNano of the last data from the module and the last frame it took
	writing         atomic.Int64 // UnixNano when the port write in progress began, 0 if none

	framesIn, framesOut, silent, dropped atomic.Uint64
	batches, gapMax, waited              atomic.Uint64 // gapMax in ms
	stalls, stallMax                     atomic.Uint64 // stallMax in ms
	realigned, muted, oddReads           atomic.Uint64
	stale                                atomic.Uint64 // bytes dropped before the call's audio began
}

// startSerialPump starts reading the port. Input is dropped until begin, and
// nothing is written until speak.
func startSerialPump(port io.ReadWriteCloser) *serialPump {
	p := &serialPump{
		port: port,
		wake: make(chan struct{}, 1),
		up:   make(chan []byte, serialUpFrames),
		out:  make(chan []byte, serialOutFrames),
		done: make(chan struct{}),
		hold: serialBatchHold,
	}
	p.lastIn.Store(time.Now().UnixNano())
	go p.readLoop()
	go p.writeLoop()
	go p.portLoop()
	return p
}

// begin starts the call's audio. Leftovers of an earlier call arrive as soon as
// the port opens, the new call's first frame only after the dial command, so a
// short quiet spell separates the two. It returns the number of bytes dropped.
func (p *serialPump) begin() uint64 {
	p.waitQuiet()
	p.live.Store(true)
	return p.stale.Load()
}

// speak turns the uplink on once the call is connected.
func (p *serialPump) speak() {
	if p.talk.Swap(true) {
		return
	}
	select {
	case p.wake <- struct{}{}: // write the lead at once
	default:
	}
}

// mute turns the uplink off ahead of hanging up.
func (p *serialPump) mute() { p.talk.Store(false) }

func (p *serialPump) alive() bool {
	select {
	case <-p.done:
		return false
	default:
		return true
	}
}

// waitQuiet returns once the module has sent nothing for serialQuiet.
func (p *serialPump) waitQuiet() {
	for end := time.Now().Add(serialQuietMax); ; {
		rest := min(serialQuiet-time.Since(time.Unix(0, p.lastIn.Load())), time.Until(end))
		if rest <= 0 {
			return
		}
		select {
		case <-p.done:
			return
		case <-time.After(rest):
		}
	}
}

// ending tells when the call's audio stopped and whether the module had time to
// play out the uplink. It had not if its own audio stopped soon after our last
// frame. A port that stalled had filled the module's buffer, about half a second
// of audio, which the pause before hanging up does not cover either.
func (p *serialPump) ending() (at time.Time, clean bool) {
	in, out := p.lastIn.Load(), p.lastOut.Load()
	if began := p.writing.Load(); began != 0 {
		p.noteStall(time.Since(time.Unix(0, began)))
	}
	clean = p.framesOut.Load() == 0 || time.Duration(in-out) >= serialPlayOut
	return time.Unix(0, max(in, out)), clean && p.writing.Load() == 0 && p.stalls.Load() == 0
}

func (p *serialPump) noteStall(took time.Duration) {
	if took < serialStall {
		return
	}
	p.stalls.Add(1)
	if ms := uint64(took.Milliseconds()); ms > p.stallMax.Load() {
		p.stallMax.Store(ms)
	}
}

func (p *serialPump) readLoop() {
	buf := make([]byte, 4096)
	pending := make([]byte, 0, 2*len(buf))
	var lastAt, batchAt time.Time
	suspect, skip := false, 0
	for {
		n, err := p.port.Read(buf)
		if n > 0 {
			p.lastIn.Store(time.Now().UnixNano())
		}
		if !p.live.Load() {
			p.stale.Add(uint64(n))
			n = 0
		}
		if n%2 == 1 {
			p.oddReads.Add(1)
		}
		pending = append(pending, buf[:n]...)
		if skip > 0 && len(pending) > 0 {
			pending, skip = append(pending[:0], pending[1:]...), 0
		}
		if len(pending) >= serialFrameBytes {
			// Decide before handing out the frames, so the writer and the
			// listener already treat this delivery as a batch. The first
			// delivery has no gap: the port may hold audio from before it opened.
			now := time.Now()
			if !lastAt.IsZero() {
				p.noteGap(now.Sub(lastAt), now, &batchAt)
			}
			lastAt = now
		}
		woke := false
		for len(pending) >= serialFrameBytes {
			frame := make([]byte, serialFrameBytes)
			copy(frame, pending)
			pending = append(pending[:0], pending[serialFrameBytes:]...)
			p.framesIn.Add(1)
			switch serialSkew(frame) {
			case 1:
				if suspect {
					suspect = false
					if len(pending) > 0 {
						pending = append(pending[:0], pending[1:]...)
					} else {
						skip = 1
					}
					if p.realigned.Add(1) == 1 {
						log.Printf("串口语音错开一个字节，第 %d 帧起已对齐（奇数长度到货 %d 次）", p.framesIn.Load()+1, p.oddReads.Load())
					}
				} else {
					suspect = true
				}
				clear(frame)
				p.muted.Add(1)
			case -1:
				suspect = false
			}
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

// serialSkew judges one frame of 16-bit little-endian audio: 1 if it is shifted
// by one byte, -1 if it is not, 0 if the frame does not tell. Quiet audio shows
// it by where the sign bytes (00 or FF) sit; louder audio by how much smoother
// speech is from sample to sample than its shifted copy, which is close to
// white noise.
func serialSkew(frame []byte) int {
	var low, high int // bytes other than 00/FF in the low and high positions
	negative := 0     // FF in the low position: the sign byte of shifted quiet audio
	for i, b := range frame {
		if i%2 == 0 && b == 0xff {
			negative++
		}
		if b != 0 && b != 0xff {
			if i%2 == 0 {
				low++
			} else {
				high++
			}
		}
	}
	switch {
	case low == 0 && high >= 8 && negative >= 8: // round loud samples have 00 here, never FF
		return 1
	case high == 0 && low >= 8:
		return -1
	case low < 8 || high < 8:
		return 0
	}
	roughness := func(b []byte) float64 {
		var sum, step, last float64
		for i := 0; i+1 < len(b); i += 2 {
			v := float64(int16(uint16(b[i]) | uint16(b[i+1])<<8))
			sum += math.Abs(v)
			if i > 0 {
				step += math.Abs(v - last)
			}
			last = v
		}
		if sum == 0 {
			return 0
		}
		return step / sum
	}
	asIs, shifted := roughness(frame), roughness(frame[1:])
	switch {
	case asIs > 1.1 && asIs < 1.55 && shifted < 0.7: // white noise is 1.33 to 1.41, high tones above
		return 1
	case shifted > 1.1 && asIs < 0.7:
		return -1
	}
	return 0
}

// noteGap switches steady pacing on when the module's audio arrives after a
// gap the lead cannot cover, and off again once no such gap has come for the
// hold time. Only readLoop calls it.
func (p *serialPump) noteGap(gap time.Duration, now time.Time, batchAt *time.Time) {
	old := p.slack.Load()
	if gap < serialBatchGap {
		if old > 0 && now.Sub(*batchAt) > p.hold {
			p.slack.Store(0)
			log.Print("串口语音恢复逐帧到达，按模块节拍收发")
		}
		return
	}
	*batchAt = now
	p.batches.Add(1)
	if ms := uint64(gap.Milliseconds()); ms > p.gapMax.Load() {
		p.gapMax.Store(ms)
	}
	if s := min(int64((gap+serialFrame-1)/serialFrame), serialBatchMax); s > old {
		p.slack.Store(s)
		if old == 0 {
			log.Printf("串口语音隔 %d ms 才到一批，上下行改为匀速", gap.Milliseconds())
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
	talking := false
	for {
		ticked := false
		select {
		case <-p.done:
			return
		case <-p.wake:
		case <-tick.C:
			ticked = true
		}
		if !p.talk.Load() {
			// The module gets nothing, but the phone's audio is still taken at the
			// module's pace, so none of it turns up late.
			talking = false
			for ; written < p.framesIn.Load(); written++ {
				select {
				case <-p.up:
				default:
				}
			}
			continue
		}
		if !talking {
			talking, written = true, p.framesIn.Load()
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
			frame := p.nextUp(silence, &deadline)
			select {
			case p.out <- frame:
			case <-p.done:
				return
			}
			written++
		}
	}
}

// portLoop writes the credited uplink. The port may stop taking data for a
// while; the queue keeps that from holding up the credits and the phone.
func (p *serialPump) portLoop() {
	for {
		select {
		case <-p.done:
			return
		case frame := <-p.out:
			if !p.talk.Load() {
				continue // muted while this frame was queued
			}
			began := time.Now()
			p.writing.Store(began.UnixNano())
			_, err := p.port.Write(frame)
			p.lastOut.Store(time.Now().UnixNano())
			p.writing.Store(0)
			if err != nil {
				p.fail(fmt.Errorf("串口写入结束: %w", err))
				return
			}
			p.noteStall(time.Since(began))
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
