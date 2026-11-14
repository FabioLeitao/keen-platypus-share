//go:build windows

package main

import (
	"errors"
	"io"
	"os"
	"syscall"
)

func ignoreSigPipe() {}

// Win32 ERROR_NO_DATA (232). Not exported by package syscall; writing to a
// closed pipe often returns this instead of ERROR_BROKEN_PIPE (109).
const errorNoData syscall.Errno = 0xE8

func isBrokenPipe(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, io.ErrClosedPipe) ||
		errors.Is(err, syscall.ERROR_BROKEN_PIPE) ||
		errors.Is(err, errorNoData) {
		return true
	}
	var pe *os.PathError
	if errors.As(err, &pe) {
		return isBrokenPipe(pe.Err)
	}
	var se *os.SyscallError
	if errors.As(err, &se) {
		return isBrokenPipe(se.Err)
	}
	return false
}
