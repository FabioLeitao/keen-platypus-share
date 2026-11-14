//go:build windows

package kpadapter

import (
	"os/exec"
)

// configureCommandProcessGroup on Windows only sets up WaitDelay-driven cancellation on the
// direct child. Grandchildren can outlive a context cancel (no job object) — see adapter docs.
func configureCommandProcessGroup(cmd *exec.Cmd) {}
