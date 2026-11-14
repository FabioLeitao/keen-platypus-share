package kpadapter

import (
	"bytes"
	"context"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// ToolExec runs a scanner binary (injectable for hermetic tests).
type ToolExec func(ctx context.Context, binPath string, args []string, dir string) (stdout, stderr []byte, exitCode int, err error)

const toolExecWaitDelay = 2 * time.Second

func defaultToolExec(ctx context.Context, binPath string, args []string, dir string, extraEnv []string) ([]byte, []byte, int, error) {
	cmd := exec.CommandContext(ctx, binPath, args...) //#nosec G204 -- binPath is a KP-resolved tool binary; args are built by KP, never from untrusted PR/issue/recon input
	cmd.Dir = dir
	cmd.Env = scrubbedEnv(extraEnv)
	cmd.WaitDelay = toolExecWaitDelay
	configureCommandProcessGroup(cmd)

	var stdoutBuf, stderrBuf bytes.Buffer
	limitState := &outputLimitState{}
	stdoutW := newLimitedWriter(&stdoutBuf, maxToolStdoutBytes, "stdout", cmd, limitState)
	stderrW := newLimitedWriter(&stderrBuf, maxToolStderrBytes, "stderr", cmd, limitState)

	cmd.Stdout = stdoutW
	cmd.Stderr = stderrW

	err := cmd.Run()
	stdout := stdoutBuf.Bytes()
	stderr := stderrBuf.Bytes()

	if limitState.err != nil {
		return stdout, stderr, 2, limitState.err
	}
	if ctx.Err() != nil {
		return stdout, stderr, 2, ctx.Err()
	}
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			code := ee.ExitCode()
			if ctx.Err() != nil {
				return stdout, stderr, 2, ctx.Err()
			}
			return stdout, stderr, code, nil
		}
		return stdout, stderr, 2, err
	}
	return stdout, stderr, 0, nil
}

func toolExecOrDefault(custom ToolExec, extraEnv []string) ToolExec {
	if custom != nil {
		return custom
	}
	return func(ctx context.Context, binPath string, args []string, dir string) ([]byte, []byte, int, error) {
		return defaultToolExec(ctx, binPath, args, dir, extraEnv)
	}
}

func toolVersion(ctx context.Context, binPath string, versionArgs []string, execFn ToolExec, extraEnv []string) string {
	dir, err := osMkdirTempVersion()
	if err != nil {
		return "unknown"
	}
	defer osRemoveAll(dir)
	out, _, code, _ := execFn(ctx, binPath, versionArgs, dir)
	if code != 0 {
		return "unknown"
	}
	line := strings.TrimSpace(string(out))
	if line == "" {
		return "unknown"
	}
	if i := strings.IndexByte(line, '\n'); i >= 0 {
		line = line[:i]
	}
	line = sanitizeToolVersionBanner(line)
	if line == "" {
		return "unknown"
	}
	return line
}

func adapterHeadSHA(head string) string {
	if head != "" {
		return head
	}
	return strings.Repeat("0", 40)
}

// scannerFailedExit is true for signal death (negative code) and tool crash (>= 2).
// Exit code 1 usually means findings for scanners that use that convention.
func scannerFailedExit(code int) bool {
	return code < 0 || code >= 2
}

type outputLimitError struct {
	stream string
	cap    int
}

func (e *outputLimitError) Error() string {
	return fmt.Sprintf("output_limit_exceeded: %s cap %d bytes", e.stream, e.cap)
}

func errOutputLimitExceeded(stream string, cap int) error {
	return &outputLimitError{stream: stream, cap: cap}
}
