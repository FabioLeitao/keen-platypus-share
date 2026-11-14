//go:build !windows

package main

import (
	"errors"
	"io"
	"os"
	"os/signal"
	"syscall"
)

func ignoreSigPipe() {
	// Match Python: SIGPIPE is ignored so a closed stdout is EPIPE, not death.
	signal.Ignore(syscall.SIGPIPE)
}

func isBrokenPipe(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, io.ErrClosedPipe) || errors.Is(err, syscall.EPIPE) {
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
