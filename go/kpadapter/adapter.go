package kpadapter

import (
	"context"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// DefaultAdapterTimeout is the per-adapter subprocess budget (#232).
const DefaultAdapterTimeout = 5 * time.Minute

// Result is one adapter run outcome before receipt normalization.
type Result struct {
	Coverage       kpreceipt.CoverageState
	CoverageReason string
	Findings       []kpreceipt.Finding
	Version        string
	Digest         string
}

// Adapter runs one deterministic scanner against a repo checkout (argv-safe; no shell).
type Adapter interface {
	Name() string
	Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error)
}
