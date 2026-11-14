//go:build unix

package kpinventory

import "syscall"

func syscallMkfifo(path string, mode uint32) error {
	return syscall.Mkfifo(path, mode)
}
