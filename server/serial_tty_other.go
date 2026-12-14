//go:build !linux

package main

import (
	"errors"
	"io"
)

func openRawTTY(string) (io.ReadWriteCloser, error) {
	return nil, errors.New("串口语音只支持 Linux 宿主")
}
