//go:build linux

package main

import (
	"io"
	"log"
	"os"
	"syscall"
	"unsafe"
)

// Missing from package syscall; values for amd64/arm64 Linux.
const (
	ttyHardwareFlowControl = 0x80000000 // CRTSCTS
	ttyFlush               = 0x540B     // TCFLSH
	ttyFlushBoth           = 2          // TCIOFLUSH
	ttyGetSerial           = 0x541E     // TIOCGSERIAL
	ttySetSerial           = 0x541F     // TIOCSSERIAL
	closingWaitNone        = 65535      // ASYNC_CLOSING_WAIT_NONE
)

// serialSettings is struct serial_struct from linux/serial.h.
type serialSettings struct {
	Type, Line                      int32
	Port                            uint32
	IRQ, Flags, FIFO, Divisor, Baud int32
	CloseDelay                      uint16
	IOType, _                       byte
	Hub6                            int32
	ClosingWait, _                  uint16
	Iomem                           uintptr
	IomemShift                      uint16
	PortHigh                        uint32
	IomapBase                       uintptr
}

// skipClosingWait stops close from waiting for unsent audio. By default the
// kernel waits up to 30 s, and a module whose call just ended may never take
// the rest; the phone state stays locked meanwhile. usb-serial drivers cannot
// discard queued output, so flushing before close would not help.
func skipClosingWait(fd uintptr) error {
	var s serialSettings
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, ttyGetSerial, uintptr(unsafe.Pointer(&s))); errno != 0 {
		return errno
	}
	if s.ClosingWait == closingWaitNone {
		return nil
	}
	s.ClosingWait = closingWaitNone
	if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, ttySetSerial, uintptr(unsafe.Pointer(&s))); errno != 0 {
		return errno
	}
	return nil
}

// openRawTTY opens the voice tty for binary PCM: no echo, no line editing, no
// flow-control characters, and nothing left over from before this call.
func openRawTTY(path string) (io.ReadWriteCloser, error) {
	f, err := os.OpenFile(path, os.O_RDWR|syscall.O_NOCTTY, 0)
	if err != nil {
		return nil, err
	}
	raw, err := f.SyscallConn()
	if err != nil {
		f.Close()
		return nil, err
	}
	var opErr, waitErr error
	err = raw.Control(func(fd uintptr) {
		ioctl := func(request, arg uintptr) {
			if opErr == nil {
				if _, _, errno := syscall.Syscall(syscall.SYS_IOCTL, fd, request, arg); errno != 0 {
					opErr = errno
				}
			}
		}
		var t syscall.Termios
		ioctl(syscall.TCGETS, uintptr(unsafe.Pointer(&t)))
		t.Iflag &^= syscall.IGNBRK | syscall.BRKINT | syscall.PARMRK | syscall.ISTRIP | syscall.INLCR | syscall.IGNCR | syscall.ICRNL | syscall.IXON | syscall.IXOFF | syscall.IXANY
		t.Oflag &^= syscall.OPOST
		t.Lflag &^= syscall.ECHO | syscall.ECHONL | syscall.ICANON | syscall.ISIG | syscall.IEXTEN
		t.Cflag &^= syscall.CSIZE | syscall.PARENB | ttyHardwareFlowControl
		t.Cflag |= syscall.CS8 | syscall.CREAD | syscall.CLOCAL
		t.Cc[syscall.VMIN] = 1
		t.Cc[syscall.VTIME] = 0
		ioctl(syscall.TCSETS, uintptr(unsafe.Pointer(&t)))
		ioctl(ttyFlush, ttyFlushBoth)
		waitErr = skipClosingWait(fd)
	})
	if err == nil {
		err = opErr
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	if waitErr != nil {
		// Calls still work; only a hang-up may take up to 30 s to finish.
		log.Printf("串口语音无法取消关闭等待: %v", waitErr)
	}
	return f, nil
}
