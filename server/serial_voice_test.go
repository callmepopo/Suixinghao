package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
	"math/rand/v2"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const serialTestTimeout = 2 * time.Second

type fakeSerialPort struct {
	input   chan []byte
	pending []byte
	closed  chan struct{}
	closes  atomic.Int32
	mu      sync.Mutex
	writes  [][]byte
	times   []time.Time

	// Set before the pump starts: from stallFrom on, the port takes no data
	// for stallFor out of every stallEvery, as the EC20 did on 12-15.
	stallFrom            time.Time
	stallEvery, stallFor time.Duration
}

func newFakeSerialPort() *fakeSerialPort {
	return &fakeSerialPort{input: make(chan []byte), closed: make(chan struct{})}
}

func (port *fakeSerialPort) Read(buf []byte) (int, error) {
	if len(port.pending) == 0 {
		select {
		case <-port.closed:
			return 0, io.ErrClosedPipe
		case chunk, ok := <-port.input:
			if !ok {
				return 0, io.EOF
			}
			port.pending = chunk
		}
	}
	count := copy(buf, port.pending)
	port.pending = port.pending[count:]
	return count, nil
}

func (port *fakeSerialPort) Write(frame []byte) (int, error) {
	if !port.stall() {
		return 0, io.ErrClosedPipe
	}
	port.mu.Lock()
	defer port.mu.Unlock()
	select {
	case <-port.closed:
		return 0, io.ErrClosedPipe
	default:
		port.writes = append(port.writes, bytes.Clone(frame))
		port.times = append(port.times, time.Now())
		return len(frame), nil
	}
}

// stall waits out a stall window; it reports false if the port closes meanwhile.
func (port *fakeSerialPort) stall() bool {
	if port.stallEvery == 0 {
		return true
	}
	since := time.Since(port.stallFrom)
	if since < 0 {
		return true
	}
	if phase := since % port.stallEvery; phase < port.stallFor {
		select {
		case <-time.After(port.stallFor - phase):
		case <-port.closed:
			return false
		}
	}
	return true
}

func (port *fakeSerialPort) Close() error {
	if port.closes.Add(1) == 1 {
		close(port.closed)
	}
	return nil
}

func (port *fakeSerialPort) waitClosed(t *testing.T) {
	t.Helper()
	select {
	case <-port.closed:
	case <-time.After(serialTestTimeout):
		t.Fatal("pump did not close the failed port")
	}
}

func (port *fakeSerialPort) feed(t *testing.T, chunk []byte) {
	t.Helper()
	select {
	case port.input <- chunk:
	case <-port.closed:
		t.Fatal("port closed before module sent audio")
	case <-time.After(serialTestTimeout):
		t.Fatal("pump did not read module audio")
	}
}

func (port *fakeSerialPort) checkUplink(t *testing.T, pump *serialPump, afterLead ...[]byte) {
	t.Helper()
	wantOut := serialLeadFrames + len(afterLead)
	deadline := time.Now().Add(serialTestTimeout)
	for pump.framesOut.Load() < uint64(wantOut) && time.Now().Before(deadline) {
		runtime.Gosched()
	}
	port.mu.Lock()
	defer port.mu.Unlock()
	in, out := pump.framesIn.Load(), pump.framesOut.Load()
	if in != uint64(len(afterLead)) || out != uint64(wantOut) || len(port.writes) != wantOut {
		t.Fatalf("in=%d out=%d writes=%d, want in=%d out=writes=%d", in, out, len(port.writes), len(afterLead), wantOut)
	}
	silence := make([]byte, 320)
	var wantSilent uint64
	for index, got := range port.writes {
		var want []byte
		if index >= serialLeadFrames {
			want = afterLead[index-serialLeadFrames]
		}
		if want == nil {
			want = silence
			wantSilent++
		}
		if !bytes.Equal(got, want) {
			t.Fatalf("uplink frame %d differs, got %d bytes, want %d", index, len(got), len(want))
		}
	}
	if got := pump.silent.Load(); got != wantSilent {
		t.Fatalf("silent=%d, want %d", got, wantSilent)
	}
}

func attachSerialListener(t *testing.T, pump *serialPump) *serialListener {
	t.Helper()
	listener, err := pump.attach()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { listener.Close() })
	return listener
}

// serialPhone writes numbered real-time frames as runAudio does: at most 120 ms
// ahead, each Write blocking while the uplink queue is full. It keeps the
// longest Write that began between from and to.
type serialPhone struct {
	blockedMax atomic.Int64
	done       chan struct{}
}

func startSerialPhone(listener *serialListener, start, from, to time.Time) *serialPhone {
	phone := &serialPhone{done: make(chan struct{})}
	go func() {
		defer close(phone.done)
		for id := uint32(1); ; id++ {
			if ahead := time.Duration(id)*serialFrame - time.Since(start); ahead > 120*time.Millisecond {
				time.Sleep(ahead - 100*time.Millisecond)
			}
			frame := bytes.Repeat([]byte{0x11}, serialFrameBytes)
			binary.LittleEndian.PutUint32(frame, id)
			began := time.Now()
			if _, err := listener.Write(frame); err != nil {
				return
			}
			if blocked := int64(time.Since(began)); began.After(from) && began.Before(to) && blocked > phone.blockedMax.Load() {
				phone.blockedMax.Store(blocked)
			}
		}
	}()
	return phone
}

// serialEar reads the listener's downlink until it closes; read its fields
// after done.
type serialEar struct {
	arrivals []time.Time
	received []byte
	done     chan struct{}
}

func startSerialEar(listener *serialListener) *serialEar {
	ear := &serialEar{done: make(chan struct{})}
	go func() {
		defer close(ear.done)
		frame := make([]byte, serialFrameBytes)
		for {
			if _, err := io.ReadFull(listener, frame); err != nil {
				return
			}
			ear.arrivals = append(ear.arrivals, time.Now())
			ear.received = append(ear.received, frame...)
		}
	}()
	return ear
}

// startTalkingPump starts a pump in the middle of a connected call.
func startTalkingPump(port *fakeSerialPort) *serialPump {
	pump := startSerialPump(port)
	pump.live.Store(true)
	pump.speak()
	return pump
}

func newSerialTestCall(t *testing.T) (*fakeSerialPort, *serialPump, *serialListener) {
	t.Helper()
	port := newFakeSerialPort()
	pump := startTalkingPump(port)
	t.Cleanup(pump.close)
	port.checkUplink(t, pump)
	return port, pump, attachSerialListener(t, pump)
}

func serialTestFrame(value byte) []byte {
	return bytes.Repeat([]byte{value}, 320)
}

func queueSerialFrame(t *testing.T, listener *serialListener, frame []byte) {
	t.Helper()
	if count, err := listener.Write(frame); err != nil || count != len(frame) {
		t.Fatalf("Write = %d, %v, want %d, nil", count, err, len(frame))
	}
}

type serialReadResult struct {
	data []byte
	err  error
}

func beginSerialRead(listener *serialListener, size int) <-chan serialReadResult {
	started := make(chan struct{})
	result := make(chan serialReadResult, 1)
	go func() {
		frame := make([]byte, size)
		close(started)
		count, err := io.ReadFull(listener, frame)
		result <- serialReadResult{frame[:count], err}
	}()
	<-started
	return result
}

func checkSerialRead(t *testing.T, result <-chan serialReadResult, want []byte, wantErr error) {
	t.Helper()
	select {
	case got := <-result:
		if got.err != wantErr || !bytes.Equal(got.data, want) {
			t.Fatalf("ReadFull = %d bytes, %v, want %d bytes, %v with matching content", len(got.data), got.err, len(want), wantErr)
		}
	case <-time.After(serialTestTimeout):
		t.Fatal("listener read did not return")
	}
}

func TestSerialPumpPacing(t *testing.T) {
	port, pump, listener := newSerialTestCall(t)
	first, second, third := serialTestFrame(1), serialTestFrame(2), serialTestFrame(3)
	scratch := make([]byte, 320)
	for _, frame := range [][]byte{first, second, third} {
		copy(scratch, frame)
		queueSerialFrame(t, listener, scratch)
	}
	clear(scratch)
	port.feed(t, serialTestFrame(4))
	port.checkUplink(t, pump, first)
	port.feed(t, bytes.Repeat(serialTestFrame(5), 2))
	port.checkUplink(t, pump, first, second, third)
	port.feed(t, bytes.Repeat(serialTestFrame(6), 2))
	port.checkUplink(t, pump, first, second, third, nil, nil)
}

func TestSerialPumpFrameAssembly(t *testing.T) {
	port, pump, listener := newSerialTestCall(t)
	audio := make([]byte, 4*320)
	for index := range audio {
		audio[index] = byte(index % 251)
	}
	offset := 0
	for _, size := range []int{7, 333, 1, 919} {
		port.feed(t, audio[offset:offset+size])
		offset += size
	}
	port.feed(t, audio[offset:])
	for start := 0; start < len(audio); start += 320 {
		checkSerialRead(t, beginSerialRead(listener, 320), audio[start:start+320], nil)
	}
	port.checkUplink(t, pump, nil, nil, nil, nil)
	if len(listener.sink) != 0 || len(listener.cur) != 0 || pump.dropped.Load() != 0 {
		t.Fatal("unexpected extra or dropped downlink audio")
	}
}

// speechLike is a voiced tone with overtones; level scales it from room noise
// to a loud voice.
func speechLike(samples int, level float64) []byte {
	out := make([]byte, 0, 2*samples)
	for i := range samples {
		x := 2 * math.Pi * float64(i) / 8000
		v := level * (0.6*math.Sin(180*x) + 0.3*math.Sin(410*x+1) + 0.1*math.Sin(930*x+2))
		out = binary.LittleEndian.AppendUint16(out, uint16(int16(v)))
	}
	return out
}

func TestSerialSkew(t *testing.T) {
	for _, level := range []float64{12, 100, 900, 9000, 30000} {
		audio := speechLike(200, level)
		if got := serialSkew(audio[:serialFrameBytes]); got != -1 {
			t.Errorf("level %v: aligned speech judged %d", level, got)
		}
		if got := serialSkew(audio[1 : serialFrameBytes+1]); got != 1 {
			t.Errorf("level %v: shifted speech judged %d", level, got)
		}
	}
	if got := serialSkew(make([]byte, serialFrameBytes)); got != 0 {
		t.Errorf("silence judged %d", got)
	}
	// Key tones, tones up to the edge of the telephone band, and noise are not skew.
	for _, low := range []float64{697, 770, 852, 941} {
		for _, high := range []float64{1209, 1336, 1477, 1633} {
			for _, level := range []float64{40, 1000, 3000, 8000, 16000} {
				key := []byte{}
				for i := range serialFrameBytes / 2 {
					x := 2 * math.Pi * float64(i) / 8000
					key = binary.LittleEndian.AppendUint16(key, uint16(int16(level*(math.Sin(low*x)+math.Sin(high*x)))))
				}
				if serialSkew(key) == 1 {
					t.Fatalf("clean key tone %v+%v at level %v judged skewed", low, high, level)
				}
			}
		}
	}
	random := rand.New(rand.NewPCG(1, 2))
	for hz := 100.0; hz < 4000; hz += 25 {
		for _, level := range []float64{40, 300, 3000, 10000, 32000} {
			tone, noise := []byte{}, []byte{}
			for i := range serialFrameBytes / 2 {
				tone = binary.LittleEndian.AppendUint16(tone, uint16(int16(level*math.Sin(2*math.Pi*hz*float64(i)/8000))))
				noise = binary.LittleEndian.AppendUint16(noise, uint16(int16(level*(2*random.Float64()-1))))
			}
			if serialSkew(tone) == 1 || serialSkew(noise) == 1 {
				t.Fatalf("clean %v Hz tone or noise at level %v judged skewed", hz, level)
			}
		}
	}
}

// A stream that starts one byte off must be heard as speech, never as noise,
// however the bytes are split into reads.
func TestSerialPumpRealignsShiftedStream(t *testing.T) {
	const frames = 20
	audio := speechLike(frames*serialFrameBytes/2, 9000)
	for _, test := range []struct {
		name  string
		lead  int // stray bytes ahead of the audio
		chunk int
		want  uint64
	}{{"shifted", 1, 320, 1}, {"shifted, odd first read", 1, 321, 1}, {"aligned", 0, 320, 0}} {
		t.Run(test.name, func(t *testing.T) {
			port, pump, listener := newSerialTestCall(t)
			stream := append(make([]byte, test.lead), audio...)
			for len(stream) > 0 {
				n := min(test.chunk, len(stream))
				port.feed(t, stream[:n])
				stream = stream[n:]
			}
			total := (test.lead + len(audio) - int(test.want)) / serialFrameBytes
			got := make([]byte, 0, len(audio))
			for range total {
				buf := make([]byte, serialFrameBytes)
				if _, err := io.ReadFull(listener, buf); err != nil {
					t.Fatal(err)
				}
				if serialSkew(buf) == 1 {
					t.Fatal("a shifted frame reached the listener")
				}
				got = append(got, buf...)
			}
			if tail := got[3*serialFrameBytes:]; !bytes.Contains(audio, tail) {
				t.Fatal("audio after realigning differs from what the module sent")
			}
			if n := pump.realigned.Load(); n != test.want {
				t.Fatalf("realigned %d times, want %d", n, test.want)
			}
		})
	}
}

// The phone keeps writing while the module asks for a whole batch at once:
// every frame of the batch must carry the phone's audio, none silence.
func TestSerialPumpBatchCarriesListenerAudio(t *testing.T) {
	port, pump, listener := newSerialTestCall(t)
	const batch = 10
	frames := make([][]byte, batch)
	for index := range frames {
		frames[index] = serialTestFrame(byte(index + 1))
	}
	written := make(chan error, 1)
	go func() {
		for _, frame := range frames {
			if _, err := listener.Write(frame); err != nil {
				written <- err
				return
			}
		}
		written <- nil
	}()
	deadline := time.Now().Add(serialTestTimeout)
	for len(pump.up) < serialUpFrames && time.Now().Before(deadline) {
		runtime.Gosched()
	}
	port.feed(t, bytes.Repeat(serialTestFrame(0xAA), batch))
	want := serialLeadFrames + batch
	for pump.framesOut.Load() < uint64(want) && time.Now().Before(deadline) {
		runtime.Gosched()
	}
	port.mu.Lock()
	if len(port.writes) < want {
		port.mu.Unlock()
		t.Fatalf("writes=%d, want at least %d", len(port.writes), want)
	}
	for index, frame := range frames {
		if !bytes.Equal(port.writes[serialLeadFrames+index], frame) {
			port.mu.Unlock()
			t.Fatalf("uplink frame %d of the batch is not the phone's audio", index)
		}
	}
	port.mu.Unlock()
	select {
	case err := <-written:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(serialTestTimeout):
		t.Fatal("the phone's writes were not all taken")
	}
}

// 12-15: the module handed its audio over in 4 KiB USB transfers, a quarter
// second at a time, whole or in a few pieces. The phone's audio must keep
// flowing, never be replaced by silence, and the far end must reach the phone
// at the pace it was spoken.
func TestSerialPumpSteadyAcrossBatches(t *testing.T) {
	if testing.Short() {
		t.Skip("real-time pacing test")
	}
	for _, pieces := range []int{1, 4} {
		t.Run(fmt.Sprintf("pieces%d", pieces), func(t *testing.T) { checkSerialBatches(t, pieces) })
	}
}

func checkSerialBatches(t *testing.T, pieces int) {
	const transfer, batches = 4096, 8
	const batchEvery = 256 * time.Millisecond
	port := newFakeSerialPort()
	pump := startTalkingPump(port)
	t.Cleanup(pump.close)
	listener := attachSerialListener(t, pump)
	start := time.Now()
	settled, end := start.Add(3*batchEvery+50*time.Millisecond), start.Add(batches*batchEvery)

	stream := make([]byte, batches*transfer)
	for index := range stream {
		stream[index] = byte(index % 251)
	}
	moduleDone := make(chan error, 1)
	go func() {
		for index := range batches {
			time.Sleep(time.Until(start.Add(time.Duration(index+1) * batchEvery)))
			chunk := stream[index*transfer : (index+1)*transfer]
			size := len(chunk) / pieces
			for part := range pieces {
				piece := chunk[part*size:]
				if part < pieces-1 {
					piece = piece[:size]
				}
				if part > 0 {
					time.Sleep(10 * time.Millisecond)
				}
				select {
				case port.input <- piece:
				case <-time.After(serialTestTimeout):
					moduleDone <- errors.New("pump did not read module audio")
					return
				}
			}
		}
		moduleDone <- nil
	}()

	phone := startSerialPhone(listener, start, settled, end)
	ear := startSerialEar(listener)
	if err := <-moduleDone; err != nil {
		t.Fatal(err)
	}
	time.Sleep(batchEvery)
	listener.Close()
	<-phone.done
	<-ear.done
	pump.close()
	arrivals, received := ear.arrivals, ear.received

	if blocked := time.Duration(phone.blockedMax.Load()); blocked > 100*time.Millisecond {
		t.Errorf("phone audio stalled %v in one write after the first batches", blocked)
	}
	port.mu.Lock()
	silence := make([]byte, serialFrameBytes)
	var last uint32
	var previous time.Time
	checked := 0
	for index, frame := range port.writes {
		at := port.times[index]
		if at.After(settled) && at.Before(end) {
			if bytes.Equal(frame, silence) {
				t.Errorf("uplink frame %d at %v is silence", index, at.Sub(start))
				break
			}
			if gap := at.Sub(previous); gap > 100*time.Millisecond {
				t.Errorf("uplink paused %v before frame %d at %v", gap, index, at.Sub(start))
				break
			}
			checked++
		}
		if !bytes.Equal(frame, silence) {
			id := binary.LittleEndian.Uint32(frame)
			if last != 0 && id != last+1 {
				t.Errorf("uplink frame %d carries phone frame %d after %d", index, id, last)
				break
			}
			last = id
		}
		previous = at
	}
	port.mu.Unlock()
	if checked < 40 {
		t.Errorf("only %d uplink frames between settling and the last batch", checked)
	}

	if len(received) < (batches-1)*transfer || !bytes.Equal(received, stream[:len(received)]) {
		t.Fatalf("downlink: %d of %d bytes, or altered", len(received), len(stream))
	}
	for index := 3; index < len(arrivals); index++ {
		if arrivals[index-3].After(settled) && arrivals[index].Sub(arrivals[index-3]) < 30*time.Millisecond {
			t.Fatalf("downlink frames %d-%d reached the phone within %v: batch not paced", index-3, index, arrivals[index].Sub(arrivals[index-3]))
		}
	}
}

// 12-15: on most EC20 dial-out calls the port took no uplink audio for
// 0.17-0.4 s about every quarter second, while the downlink kept coming frame by
// frame. The phone's audio must keep flowing on time and reach the port whole:
// in order and without silence.
func TestSerialPumpPortStall(t *testing.T) {
	if testing.Short() {
		t.Skip("real-time pacing test")
	}
	const frames = 100 // 2 s of module audio, frame by frame
	port := newFakeSerialPort()
	start := time.Now()
	port.stallFrom, port.stallEvery, port.stallFor = start.Add(150*time.Millisecond), 250*time.Millisecond, 200*time.Millisecond
	pump := startTalkingPump(port)
	t.Cleanup(pump.close)
	port.checkUplink(t, pump) // the lead goes out before the phone writes
	listener := attachSerialListener(t, pump)
	end := start.Add(frames * serialFrame)
	phone := startSerialPhone(listener, start, start.Add(100*time.Millisecond), end)
	ear := startSerialEar(listener)

	for index := range frames {
		time.Sleep(time.Until(start.Add(time.Duration(index+1) * serialFrame)))
		port.feed(t, serialTestFrame(byte(index)))
	}
	want := uint64(serialLeadFrames + frames)
	for deadline := time.Now().Add(serialTestTimeout); pump.framesOut.Load() < want && time.Now().Before(deadline); {
		time.Sleep(5 * time.Millisecond)
	}
	listener.Close()
	<-phone.done
	<-ear.done
	pump.close()

	if blocked := time.Duration(phone.blockedMax.Load()); blocked > 60*time.Millisecond {
		t.Errorf("phone audio stalled %v in one write while the port stalled", blocked)
	}
	if got := pump.framesOut.Load(); got != want {
		t.Errorf("port took %d frames, want lead and credits %d", got, want)
	}
	if got := pump.silent.Load(); got != serialLeadFrames {
		t.Errorf("silent=%d, want only the %d lead frames", got, serialLeadFrames)
	}
	port.mu.Lock()
	var last uint32
	for index, frame := range port.writes[serialLeadFrames:] {
		if id := binary.LittleEndian.Uint32(frame); id != last+1 {
			t.Errorf("uplink frame %d carries phone frame %d after %d", index+serialLeadFrames, id, last)
			break
		} else {
			last = id
		}
	}
	port.mu.Unlock()
	if pump.stalls.Load() < 4 || pump.stallMax.Load() < 100 {
		t.Errorf("stalls=%d longest=%dms, want the port stalls counted", pump.stalls.Load(), pump.stallMax.Load())
	}
	if got := len(ear.received) / serialFrameBytes; got < frames-1 {
		t.Errorf("phone heard %d of %d downlink frames", got, frames)
	}
}

// Steady pacing starts after a gap the lead cannot cover and ends once such
// gaps stop.
func TestSerialPumpBatchModeEnds(t *testing.T) {
	oldHold := serialBatchHold
	serialBatchHold = 30 * time.Millisecond
	t.Cleanup(func() { serialBatchHold = oldHold })
	port, pump, listener := newSerialTestCall(t)
	feed := func(value byte) {
		t.Helper()
		frame := serialTestFrame(value)
		port.feed(t, frame)
		checkSerialRead(t, beginSerialRead(listener, 320), frame, nil)
	}
	feed(1)
	time.Sleep(150 * time.Millisecond)
	feed(2)
	if got := pump.slack.Load(); got < 5 || got > serialBatchMax {
		t.Fatalf("slack=%d after a 150 ms gap, want about 8", got)
	}
	time.Sleep(serialBatchHold + 20*time.Millisecond) // shorter than serialBatchGap
	feed(3)
	if got := pump.slack.Load(); got != 0 {
		t.Fatalf("slack=%d after the hold, want 0", got)
	}
	if pump.batches.Load() != 1 || pump.gapMax.Load() < 150 {
		t.Fatalf("batches=%d longest gap=%dms, want 1 and at least 150", pump.batches.Load(), pump.gapMax.Load())
	}
}

func TestSerialListenerLifecycle(t *testing.T) {
	port, pump, first := newSerialTestCall(t)
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	checkSerialRead(t, beginSerialRead(first, 320), nil, io.EOF)
	port.feed(t, serialTestFrame(1))
	port.checkUplink(t, pump, nil)

	second := attachSerialListener(t, pump)
	fresh := serialTestFrame(2)
	port.feed(t, fresh)
	checkSerialRead(t, beginSerialRead(second, 320), fresh, nil)
	port.checkUplink(t, pump, nil, nil)
}

func TestSerialListenerCloseWithPartialFrame(t *testing.T) {
	port, _, listener := newSerialTestCall(t)
	frame := serialTestFrame(7)
	port.feed(t, frame)
	checkSerialRead(t, beginSerialRead(listener, 160), frame[:160], nil)
	if err := listener.Close(); err != nil {
		t.Fatal(err)
	}
	checkSerialRead(t, beginSerialRead(listener, 320), nil, io.EOF)
}

func TestSerialListenerReattachDrainsUplink(t *testing.T) {
	port, pump, first := newSerialTestCall(t)
	for index := range serialUpFrames {
		queueSerialFrame(t, first, serialTestFrame(byte(index+1)))
	}
	if err := first.Close(); err != nil {
		t.Fatal(err)
	}
	second := attachSerialListener(t, pump)
	if queued := len(pump.up); queued != 0 {
		t.Fatalf("attach left %d stale frames queued", queued)
	}
	fresh := serialTestFrame(9)
	queueSerialFrame(t, second, fresh)
	port.feed(t, bytes.Repeat(serialTestFrame(8), 2))
	port.checkUplink(t, pump, fresh, nil)
}

func TestSerialPumpPortFailure(t *testing.T) {
	port, pump, listener := newSerialTestCall(t)
	blocked := beginSerialRead(listener, 320)
	select {
	case <-blocked:
		t.Fatal("listener returned before port failure")
	default:
	}
	close(port.input)
	checkSerialRead(t, blocked, nil, io.EOF)
	port.waitClosed(t)
	if next, err := pump.attach(); err == nil || next != nil {
		t.Fatal("attach succeeded after port failure")
	}
	pump.close()
	pump.close()
	if got := port.closes.Load(); got != 1 {
		t.Fatalf("port closed %d times, want once", got)
	}
}

func TestSerialListenerWriteAfterClose(t *testing.T) {
	for _, cause := range []string{"listener", "portEOF"} {
		t.Run(cause, func(t *testing.T) {
			port, _, listener := newSerialTestCall(t)
			if cause == "listener" {
				if err := listener.Close(); err != nil {
					t.Fatal(err)
				}
			} else {
				close(port.input)
				port.waitClosed(t)
			}
			frame := serialTestFrame(1)
			for range 128 {
				if count, err := listener.Write(frame); count != 0 || err == nil {
					t.Fatalf("Write after %s = %d, %v, want 0 and an error", cause, count, err)
				}
			}
		})
	}
}

func TestEnsureSerialVoice(t *testing.T) {
	const query = "AT+QPCMV?"
	const ready = "\r\n+QPCMV: 1,0\r\nOK\r\n"
	const soundCard = "+QPCMV: 1,2"
	const off = "+QPCMV: 0,0"
	// HiDeck strips +QPCMV lines from AT answers, so through HiDeck a query
	// answers with nothing; the OK to the switch is then the confirmation.
	const hidden = ""
	switchMode := []string{query, "AT+QPCMV=0", "AT+QPCMV=1,0", query}
	atErr := errors.New("AT failed")
	for _, test := range []struct {
		name, initial, final string
		failAt               int
		want                 []string
		ok                   bool
	}{
		{"alreadyReady", ready, "", 0, switchMode[:1], true},
		{"soundCard", soundCard, ready, 0, switchMode, true},
		{"disabled", off, ready, 0, switchMode, true},
		{"stillSoundCard", soundCard, soundCard, 0, switchMode, false},
		{"stillDisabled", off, off, 0, switchMode, false},
		{"hiddenByHiDeck", hidden, hidden, 0, switchMode, true},
		{"hiddenAfterSwitch", soundCard, "OK", 0, switchMode, true},
		{"queryError", "", "", 1, switchMode[:1], false},
		{"disableError", soundCard, "", 2, switchMode[:2], false},
		{"enableError", hidden, "", 3, switchMode[:3], false},
		{"verifyError", soundCard, "", 4, switchMode, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			oldAT := phoneAT
			t.Cleanup(func() { phoneAT = oldAT })
			var commands []string
			phoneAT = func(_, command string) (string, error) {
				commands = append(commands, command)
				switch len(commands) {
				case test.failAt:
					return "", atErr
				case 1:
					return test.initial, nil
				case 4:
					return test.final, nil
				default:
					return "OK", nil
				}
			}
			err := ensureSerialVoice()
			if !slices.Equal(commands, test.want) {
				t.Errorf("commands = %q, want %q", commands, test.want)
			}
			switch {
			case test.failAt != 0:
				if !errors.Is(err, atErr) {
					t.Fatalf("got %v, want AT error on command %d", err, test.failAt)
				}
			case test.ok && err != nil:
				t.Fatal(err)
			case !test.ok && err == nil:
				t.Fatal("accepted a module that reports another voice route")
			}
		})
	}
}

func TestSerialRoute(t *testing.T) {
	oldOpen, oldAT := openSerialVoice, phoneAT
	serialSession.Lock()
	oldPump := serialSession.pump
	serialSession.pump = nil
	serialSession.Unlock()
	t.Cleanup(func() {
		serialSession.Lock()
		active := serialSession.pump
		serialSession.pump = oldPump
		serialSession.Unlock()
		if active != nil {
			active.close()
		}
		openSerialVoice, phoneAT = oldOpen, oldAT
	})

	var commands []string
	phoneAT = func(_, command string) (string, error) {
		commands = append(commands, command)
		return "+QPCMV: 1,0", nil
	}
	var ports []*fakeSerialPort
	var openErr error
	openSerialVoice = func() (io.ReadWriteCloser, error) {
		if openErr != nil {
			return nil, openErr
		}
		port := newFakeSerialPort()
		ports = append(ports, port)
		return port, nil
	}
	open := func(action string) *serialPump {
		t.Helper()
		before := len(ports)
		if err := serialRoute(action); err != nil {
			t.Fatal(err)
		}
		pump := currentSerialPump()
		if len(ports) != before+1 || pump == nil || pump.port != ports[before] {
			t.Fatalf("%s did not install a newly opened port", action)
		}
		return pump
	}

	first := open("open")
	second := open("open")
	if first == second || ports[0].closes.Load() != 1 || ports[1].closes.Load() != 0 {
		t.Fatal("open must replace the old pump and close only its port")
	}
	if err := serialRoute("start"); err != nil || currentSerialPump() != second || len(ports) != 2 {
		t.Fatalf("start = %v, want the port opened ahead of the call kept", err)
	}
	if len(commands) != 0 {
		t.Fatalf("unexpected AT commands on start: %q", commands)
	}
	if err := serialRoute("stop"); err != nil {
		t.Fatal(err)
	}
	if currentSerialPump() != nil || ports[1].closes.Load() != 1 {
		t.Fatal("stop did not clear the pump and close its port")
	}
	// The module refuses to change its voice route just after a call, so
	// stop only closes the port; prepareCall switches before the next call.
	if len(commands) != 0 {
		t.Fatalf("stop sent AT commands %q, want none", commands)
	}
	open("start").close() // the port fails between the dial command and the call showing up
	open("start")
	openErr = errors.New("port unavailable")
	if err := serialRoute("open"); !errors.Is(err, openErr) {
		t.Fatalf("open = %v, want open error", err)
	}
	if currentSerialPump() != nil || ports[3].closes.Load() != 1 {
		t.Fatal("failed open left the old pump or port open")
	}
	if err := serialRoute("start"); !errors.Is(err, openErr) || currentSerialPump() != nil {
		t.Fatalf("start with no pump and unavailable port: got %v, want open error and no pump", err)
	}
	openErr = nil
	if err := serialRoute("unknown"); err == nil {
		t.Fatal("accepted unknown route action")
	}
}

func TestSerialVoiceTTY(t *testing.T) {
	// Real sysfs: /sys/class/tty/ttyUSB5/device resolves to the usb-serial port
	// .../1-10/1-10:1.1/ttyUSB5, whose parent is the USB interface.
	for _, layout := range []string{"sysfs"} {
		t.Run(layout, func(t *testing.T) {
			root := t.TempDir()
			for _, device := range []struct{ tty, bus, iface string }{
				{"ttyUSB4", "1-10", "1-10:1.0"},
				{"ttyUSB5", "1-10", "1-10:1.1"},
				{"ttyUSB1", "1-5", "1-5:1.1"},
			} {
				target := filepath.Join(root, "usb", device.bus, device.iface, device.tty)
				entry := filepath.Join(root, device.tty)
				for _, dir := range []string{target, entry} {
					if err := os.MkdirAll(dir, 0700); err != nil {
						t.Fatal(err)
					}
				}
				if err := os.Symlink(target, filepath.Join(entry, "device")); err != nil {
					t.Fatal(err)
				}
			}
			for _, test := range []struct{ iface, want string }{
				{"1-10:1.1", "/dev/ttyUSB5"},
				{"1-5:1.1", "/dev/ttyUSB1"},
			} {
				got, err := serialVoiceTTY(root, test.iface)
				if err != nil || got != test.want {
					t.Errorf("serialVoiceTTY(%q) = %q, %v, want %q", test.iface, got, err, test.want)
				}
			}
			for _, iface := range []string{"ttyUSB5", "../1-10:1.1", "", "1-10", "1-10:1.2"} {
				if got, err := serialVoiceTTY(root, iface); err == nil || got != "" {
					t.Errorf("serialVoiceTTY(%q) = %q, %v, want rejection", iface, got, err)
				}
			}
		})
	}
}

func TestSerialVoiceVendor(t *testing.T) {
	root := t.TempDir()
	device := filepath.Join(root, "1-10")
	if err := os.Mkdir(device, 0700); err != nil {
		t.Fatal(err)
	}
	const iface = "1-10:1.1"
	if err := serialVoiceVendor(root, iface); err == nil {
		t.Fatal("accepted missing idVendor")
	}
	for _, test := range []struct {
		vendor string
		accept bool
	}{{"2c7c\n", true}, {"ffff\n", false}} {
		if err := os.WriteFile(filepath.Join(device, "idVendor"), []byte(test.vendor), 0600); err != nil {
			t.Fatal(err)
		}
		if err := serialVoiceVendor(root, iface); (err == nil) != test.accept {
			t.Errorf("vendor %q: err=%v, want accepted=%t", test.vendor, err, test.accept)
		}
	}
}

func TestLocateSerialVoice(t *testing.T) {
	type module struct{ bus, vendor, id, product string }
	ec20 := func(bus string) module { return module{bus, "2c7c", "0125", "Android"} }
	qdc507 := module{"1-5", "2c7c", "0125", "Baiwang"}
	for _, test := range []struct {
		name, configured string
		modules          []module
		want             string // interface; empty means an error
	}{
		{"onlyEC20", "", []module{ec20("1-9")}, "1-9:1.1"},
		{"auto", " AUTO ", []module{ec20("1-9")}, "1-9:1.1"},
		{"besideQDC507", "", []module{qdc507, ec20("1-9")}, "1-9:1.1"},
		{"movedToAnotherPort", "", []module{qdc507, ec20("1-10")}, "1-10:1.1"},
		{"behindHub", "", []module{ec20("2-1.4")}, "2-1.4:1.1"},
		{"unconvertedQDC507", "", []module{{"1-5", "2ca3", "4006", "Baiwang"}, ec20("1-9")}, "1-9:1.1"},
		{"onlyQDC507", "", []module{qdc507}, ""},
		{"noProductName", "", []module{{"1-9", "2c7c", "0125", ""}}, ""},
		{"otherQuectel", "", []module{{"1-9", "2c7c", "0800", "RM500Q"}}, ""},
		{"none", "", nil, ""},
		{"twoEC20", "", []module{ec20("1-9"), ec20("1-10")}, ""},
		{"twoEC20Configured", "1-10:1.1", []module{ec20("1-9"), ec20("1-10")}, "1-10:1.1"},
		{"staleConfiguredPort", "1-10:1.1", []module{ec20("1-9")}, ""},
	} {
		t.Run(test.name, func(t *testing.T) {
			usb, tty := t.TempDir(), t.TempDir()
			want := ""
			for i, m := range test.modules {
				name := fmt.Sprintf("ttyUSB%d", 4*i+1)
				target := filepath.Join(usb, m.bus, m.bus+":1.1", name)
				for _, dir := range []string{target, filepath.Join(tty, name)} {
					if err := os.MkdirAll(dir, 0700); err != nil {
						t.Fatal(err)
					}
				}
				if err := os.Symlink(target, filepath.Join(tty, name, "device")); err != nil {
					t.Fatal(err)
				}
				for attr, value := range map[string]string{"idVendor": m.vendor, "idProduct": m.id, "product": m.product} {
					if err := os.WriteFile(filepath.Join(usb, m.bus, attr), []byte(value+"\n"), 0600); err != nil {
						t.Fatal(err)
					}
				}
				if m.bus+":1.1" == test.want {
					want = "/dev/" + name
				}
			}
			t.Setenv("VOICE_WEB_SERIAL_INTERFACE", test.configured)
			iface, path, err := locateSerialVoice(usb, tty)
			if test.want == "" {
				if err == nil {
					t.Fatalf("got %q %q, want an error", iface, path)
				}
				return
			}
			if err != nil || iface != test.want || path != want {
				t.Fatalf("got %q %q %v, want %q %q", iface, path, err, test.want, want)
			}
		})
	}
}

func TestSerialVoiceMode(t *testing.T) {
	for _, test := range []struct {
		mode string
		want bool
	}{{"", false}, {"serial", true}, {"SERIAL", true}, {"alsa", false}} {
		t.Setenv("VOICE_WEB_AUDIO_MODE", test.mode)
		if got := serialVoiceMode(); got != test.want {
			t.Errorf("mode %q = %t, want %t", test.mode, got, test.want)
		}
	}
}

func TestPrepareCallSwitchesSerialVoiceWithOneRetry(t *testing.T) {
	oldRoute, oldAT, oldRetry := moduleRoute, phoneAT, serialPrepareRetry
	t.Cleanup(func() { moduleRoute, phoneAT, serialPrepareRetry = oldRoute, oldAT, oldRetry })
	serialPrepareRetry = time.Millisecond
	var routes []string
	moduleRoute = func(action string) error { routes = append(routes, action); return nil }

	for _, test := range []struct {
		name     string
		serial   bool
		failures int // leading AT+QPCMV=0 refusals
		wantErr  bool
		wantSets int // AT+QPCMV=1,0 commands sent
	}{
		{"alsa", false, 0, false, 0},
		{"serial", true, 0, false, 1},
		{"serialRetry", true, 1, false, 1},
		{"serialFails", true, 2, true, 0},
	} {
		t.Run(test.name, func(t *testing.T) {
			if test.serial {
				t.Setenv("VOICE_WEB_AUDIO_MODE", "serial")
			} else {
				t.Setenv("VOICE_WEB_AUDIO_MODE", "")
			}
			routes = nil
			refusals, sets := test.failures, 0
			phoneAT = func(_, command string) (string, error) {
				switch command {
				case "AT+QPCMV=0":
					if refusals > 0 {
						refusals--
						return "", errors.New("ERROR")
					}
				case "AT+QPCMV=1,0":
					sets++
				}
				return "", nil // HiDeck hides +QPCMV answers
			}
			err := prepareCall()
			if (err != nil) != test.wantErr || sets != test.wantSets {
				t.Fatalf("err=%v sets=%d, want error %t and %d sets", err, sets, test.wantErr, test.wantSets)
			}
			want := []string{"stop"}
			if test.serial && !test.wantErr {
				want = []string{"stop", "open"} // read the call's audio from its first frame
			}
			if !slices.Equal(routes, want) {
				t.Fatalf("routes = %q, want %q", routes, want)
			}
		})
	}
}
