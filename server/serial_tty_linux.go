//go:build linux

package main

import (
	"io"
	"os"
	"syscall"
	"unsafe"
)

// Missing from package syscall; values for amd64/arm64 Linux.
const (
	ttyHardwareFlowControl = 0x80000000 // CRTSCTS
	ttyFlush               = 0x540B     // TCFLSH
	ttyFlushBoth           = 2          // TCIOFLUSH
)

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
	var opErr error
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
	})
	if err == nil {
		err = opErr
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return f, nil
}
