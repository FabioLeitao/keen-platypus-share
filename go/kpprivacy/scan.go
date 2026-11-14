package kpprivacy

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"
)

// DefaultScanTimeout bounds the data-boar one-shot scan subprocess (#235).
const DefaultScanTimeout = 5 * time.Minute

// ScanExec runs data-boar with argv and working directory (hermetic tests inject this).
type ScanExec func(ctx context.Context, binPath string, args []string, workDir string) (stdout []byte, stderr []byte, exitCode int, err error)

// ScanConfig controls scan subprocess behavior.
type ScanConfig struct {
	ScanExec ScanExec
	Timeout  time.Duration
}

func runDataBoarScan(ctx context.Context, binPath string, workDir string, repoRoot string, scopedRel []string, cfg ScanConfig) (string, error) {
	if err := os.MkdirAll(workDir, 0o700); err != nil {
		return "", err
	}
	targetDirs, err := filesystemTargetDirs(repoRoot, scopedRel)
	if err != nil {
		return "", err
	}
	configPath, err := writeScanConfig(workDir, targetDirs)
	if err != nil {
		return "", err
	}
	args := []string{"--config", configPath, "--no-progress"}
	execFn := cfg.ScanExec
	if execFn == nil {
		execFn = defaultScanExec
	}
	timeout := cfg.Timeout
	if timeout <= 0 {
		timeout = DefaultScanTimeout
	}
	runCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	stdout, stderr, code, runErr := execFn(runCtx, binPath, args, workDir)
	if runErr != nil {
		return "", fmt.Errorf("kp-privacy: scan subprocess: %w", runErr)
	}
	if code != 0 {
		msg := strings.TrimSpace(string(stderr))
		if msg == "" {
			msg = strings.TrimSpace(string(stdout))
		}
		return "", fmt.Errorf("kp-privacy: scan exit %d: %s", code, msg)
	}
	session, err := parseScanSession(stdout, stderr)
	if err != nil {
		return "", err
	}
	return session, nil
}

func defaultScanExec(ctx context.Context, binPath string, args []string, workDir string) ([]byte, []byte, int, error) {
	cmd := execCommandContext(ctx, binPath, args...)
	cmd.Dir = workDir
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	if ctx.Err() != nil {
		return stdout.Bytes(), stderr.Bytes(), 2, ctx.Err()
	}
	if err != nil {
		if ee, ok := err.(*exec.ExitError); ok {
			return stdout.Bytes(), stderr.Bytes(), ee.ExitCode(), nil
		}
		return stdout.Bytes(), stderr.Bytes(), 2, err
	}
	return stdout.Bytes(), stderr.Bytes(), 0, nil
}

func parseScanSession(stdout, stderr []byte) (string, error) {
	combined := string(stdout) + "\n" + string(stderr)
	const prefix = "Scan session:"
	for _, line := range strings.Split(combined, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, prefix) {
			id := strings.TrimSpace(strings.TrimPrefix(line, prefix))
			if id != "" {
				return id, nil
			}
		}
	}
	return "", fmt.Errorf("kp-privacy: scan output missing %q line", strings.TrimSpace(prefix))
}
