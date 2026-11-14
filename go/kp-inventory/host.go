package kpinventory

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"strings"
	"time"
)

// AllHostToolNames is the fixed allowlist of KP adapter binaries probed on the host PATH (schema parity).
var AllHostToolNames = []string{
	"antq",
	"bandit",
	"data-boar",
	"gitleaks",
	"gosec",
	"govulncheck",
	"grype",
	"hadolint",
	"kics",
	"lynis",
	"oscap",
	"osv-scanner",
	"ruff",
	"semgrep",
	"shellcheck",
	"trivy",
	"zizmor",
}

// HostProbe hooks PATH lookup and version argv probes (injectable for hermetic tests).
type HostProbe struct {
	LookPath      func(file string) (string, error)
	CommandOutput func(ctx context.Context, binPath string, args []string) ([]byte, error)
}

var hostProbe = defaultHostProbe()

// SetHostProbe replaces the global host probe (tests only; call ResetHostProbe in cleanup).
func SetHostProbe(p HostProbe) {
	hostProbe = p
}

// ResetHostProbe restores production PATH probing.
func ResetHostProbe() {
	hostProbe = defaultHostProbe()
}

func defaultHostProbe() HostProbe {
	return HostProbe{
		LookPath: exec.LookPath,
		CommandOutput: func(ctx context.Context, binPath string, args []string) ([]byte, error) {
			cmd := exec.CommandContext(ctx, binPath, args...) //#nosec G204 -- bin is a KP-resolved tool path; argv built by KP, not from untrusted input
			return cmd.Output()
		},
	}
}

// HermeticHostProbe marks every allowlisted tool unavailable (stable golden output).
func HermeticHostProbe() HostProbe {
	return HostProbe{
		LookPath: func(string) (string, error) {
			return "", fmt.Errorf("not found")
		},
		CommandOutput: func(context.Context, string, []string) ([]byte, error) {
			return nil, fmt.Errorf("not executed")
		},
	}
}

// ProbeHostTools resolves allowlisted adapters on the host PATH and records availability only.
// It never executes binaries from the target repository.
// Set KP_INVENTORY_HERMETIC_HOST=1 for deterministic output (golden tests and CI fixtures).
func ProbeHostTools() []HostTool {
	if os.Getenv("KP_INVENTORY_HERMETIC_HOST") == "1" {
		return probeHostTools(HermeticHostProbe())
	}
	return probeHostTools(hostProbe)
}

func probeHostTools(p HostProbe) []HostTool {
	out := make([]HostTool, 0, len(AllHostToolNames))
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	for _, name := range AllHostToolNames {
		tool := HostTool{Name: name, Available: false, Version: ""}
		bin, err := p.LookPath(name)
		if err != nil || strings.TrimSpace(bin) == "" {
			out = append(out, tool)
			continue
		}
		tool.Available = true
		raw, err := p.CommandOutput(ctx, bin, []string{"--version"})
		if err == nil {
			tool.Version = normalizeVersion(name, string(raw))
		}
		out = append(out, tool)
	}
	sortHostTools(out)
	return out
}

func normalizeVersion(toolName, raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	raw = strings.TrimSpace(strings.Split(raw, "\n")[0])
	lower := strings.ToLower(raw)
	prefixes := []string{
		toolName + " version ",
		toolName + " ",
		strings.ReplaceAll(toolName, "-", " ") + " version ",
	}
	for _, prefix := range prefixes {
		if strings.HasPrefix(lower, prefix) {
			raw = strings.TrimSpace(raw[len(prefix):])
			lower = strings.ToLower(raw)
			break
		}
	}
	if len(raw) > 1 && raw[0] == 'v' {
		c := raw[1]
		if c >= '0' && c <= '9' {
			raw = raw[1:]
		}
	}
	return strings.TrimSpace(raw)
}
