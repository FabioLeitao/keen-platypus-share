package kpreceipt

import (
	"fmt"
	"strings"
)

// RunSurface labels which code-security surface produced the receipt (#244).
type RunSurface string

const (
	SurfacePrePR    RunSurface = "pre-pr"
	SurfacePeriodic RunSurface = "periodic"
)

// AllRunSurfaces lists valid surface values (schema parity).
var AllRunSurfaces = []RunSurface{SurfacePrePR, SurfacePeriodic}

func validRunSurface(s string) bool {
	switch RunSurface(s) {
	case SurfacePrePR, SurfacePeriodic:
		return true
	default:
		return false
	}
}

// ParseRunSurfaceFlag validates CLI --surface values.
func ParseRunSurfaceFlag(raw string) (RunSurface, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", nil
	}
	if !validRunSurface(raw) {
		return "", fmt.Errorf("surface must be pre-pr or periodic")
	}
	return RunSurface(raw), nil
}
