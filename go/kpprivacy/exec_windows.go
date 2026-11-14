//go:build windows

package kpprivacy

import (
	"context"
	"os/exec"
)

func execCommandContext(ctx context.Context, name string, arg ...string) *exec.Cmd {
	return exec.CommandContext(ctx, name, arg...)
}
