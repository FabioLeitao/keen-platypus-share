package kpprivacy

import (
	"bytes"
	"context"
	"strings"
)

// BoarExec runs argv against an already-resolved data-boar binary (injectable for tests).
type BoarExec func(ctx context.Context, binPath string, args []string) (stdout []byte, stderr []byte, err error)

// SupportsExportL1 probes whether the binary advertises --export-l1 (metadata-only export).
func SupportsExportL1(ctx context.Context, binPath string, exec BoarExec) bool {
	if exec == nil {
		exec = defaultBoarExec
	}
	out, _, err := exec(ctx, binPath, []string{"--help"})
	if err != nil {
		return false
	}
	text := string(out)
	return strings.Contains(text, "--export-l1") || strings.Contains(text, "export-l1")
}

func defaultBoarExec(ctx context.Context, binPath string, args []string) ([]byte, []byte, error) {
	cmd := execCommandContext(ctx, binPath, args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	return stdout.Bytes(), stderr.Bytes(), err
}
