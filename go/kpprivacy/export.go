package kpprivacy

import (
	"context"
	"fmt"
	"strings"
)

func runExportL1(ctx context.Context, binPath string, sessionID string, workDir string, cfg ScanConfig) ([]byte, error) {
	sessionID = strings.TrimSpace(sessionID)
	if sessionID == "" {
		return nil, fmt.Errorf("kp-privacy: empty session id for l1 export")
	}
	args := []string{"--export-l1", sessionID}
	execFn := cfg.ScanExec
	if execFn == nil {
		execFn = defaultScanExec
	}
	stdout, stderr, code, runErr := execFn(ctx, binPath, args, workDir)
	if runErr != nil {
		return nil, fmt.Errorf("kp-privacy: export-l1 subprocess: %w", runErr)
	}
	if code != 0 {
		msg := strings.TrimSpace(string(stderr))
		if msg == "" {
			msg = strings.TrimSpace(string(stdout))
		}
		return nil, fmt.Errorf("kp-privacy: export-l1 exit %d: %s", code, msg)
	}
	out := bytesTrim(stdout)
	if len(out) == 0 {
		return nil, fmt.Errorf("kp-privacy: export-l1 produced empty output")
	}
	return out, nil
}

func bytesTrim(b []byte) []byte {
	return []byte(strings.TrimSpace(string(b)))
}
