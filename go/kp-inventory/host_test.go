package kpinventory

import (
	"context"
	"fmt"
	"testing"
)

func TestNormalizeVersion_stripsCommonPrefixes(t *testing.T) {
	if got := normalizeVersion("semgrep", "semgrep version 1.72.0\n"); got != "1.72.0" {
		t.Fatalf("got %q", got)
	}
	if got := normalizeVersion("gitleaks", "v8.18.0"); got != "8.18.0" {
		t.Fatalf("got %q", got)
	}
}

func TestProbeHostTools_usesInjectableLookPath(t *testing.T) {
	probe := HostProbe{
		LookPath: func(name string) (string, error) {
			if name == "semgrep" {
				return "/usr/bin/semgrep", nil
			}
			return "", fmt.Errorf("missing")
		},
		CommandOutput: func(_ context.Context, binPath string, args []string) ([]byte, error) {
			if binPath == "/usr/bin/semgrep" && len(args) == 1 && args[0] == "--version" {
				return []byte("semgrep version 2.0.0\n"), nil
			}
			return nil, fmt.Errorf("unexpected")
		},
	}
	tools := probeHostTools(probe)
	var semgrep *HostTool
	for i := range tools {
		if tools[i].Name == "semgrep" {
			semgrep = &tools[i]
			break
		}
	}
	if semgrep == nil {
		t.Fatal("semgrep entry missing")
	}
	if !semgrep.Available || semgrep.Version != "2.0.0" {
		t.Fatalf("semgrep: %+v", *semgrep)
	}
	for _, tool := range tools {
		if tool.Name == "gitleaks" && tool.Available {
			t.Fatal("gitleaks should be unavailable in mock")
		}
	}
}
