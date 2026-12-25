//go:build linux

package main

import (
	"os"
	"path/filepath"
	"testing"
	"unsafe"
)

// The layout must match struct serial_struct in linux/serial.h (64-bit).
func TestSerialSettingsLayout(t *testing.T) {
	var s serialSettings
	if size, wait := unsafe.Sizeof(s), unsafe.Offsetof(s.ClosingWait); size != 72 || wait != 40 {
		t.Fatalf("size = %d, closing_wait at %d, want 72 and 40", size, wait)
	}
}

func TestSkipClosingWaitReportsUnsupportedDevice(t *testing.T) {
	f, err := os.Create(filepath.Join(t.TempDir(), "file"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if err := skipClosingWait(f.Fd()); err == nil {
		t.Fatal("a regular file has no serial settings")
	}
}
