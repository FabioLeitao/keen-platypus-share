//go:build windows

package main

import "syscall"

func errBrokenPipeForTest() error {
	return syscall.ERROR_BROKEN_PIPE
}
