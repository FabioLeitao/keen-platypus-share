//go:build unix

package kpprivacy

import (
	"context"
	"os/exec"
)

func execCommandContext(ctx context.Context, name string, arg ...string) *exec.Cmd {
	return exec.CommandContext(ctx, name, arg...) //#nosec G204 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
}
