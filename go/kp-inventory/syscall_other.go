//go:build !unix

package kpinventory

import "fmt"

func syscallMkfifo(path string, mode uint32) error {
	return fmt.Errorf("mkfifo not supported on this platform")
}
