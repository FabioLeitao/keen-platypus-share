package kpadapter

import (
	"context"
	"strings"
	"time"
)

const versionProbeTimeout = 15 * time.Second

func adapterVersionArgs(adapterName string) []string {
	switch adapterName {
	case GitleaksToolName:
		return []string{"version"}
	case GosecToolName, GovulncheckToolName:
		return []string{"-version"}
	case KicsToolName:
		return []string{"version"}
	default:
		return []string{"--version"}
	}
}

func probeToolVersion(parent context.Context, adapterName, binPath string) string {
	if binPath == "" {
		return "unknown"
	}
	args := adapterVersionArgs(adapterName)
	ctx, cancel := context.WithTimeout(parent, versionProbeTimeout)
	defer cancel()
	execFn := func(ctx context.Context, binPath string, args []string, dir string) ([]byte, []byte, int, error) {
		return defaultToolExec(ctx, binPath, args, dir, nil)
	}
	v := toolVersion(ctx, binPath, args, execFn, nil)
	if v == "" {
		return "unknown"
	}
	return v
}

func ensureToolVersion(ctx context.Context, adapterName, binPath, fromResult string) string {
	if strings.TrimSpace(fromResult) != "" {
		return fromResult
	}
	return probeToolVersion(ctx, adapterName, binPath)
}
