package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpprivacy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// DataBoarToolName is the inventory adapter id for the Data Boar privacy detector (#235).
const DataBoarToolName = kpprivacy.ToolName

// DataBoarAdapter runs the kpprivacy subprocess bridge (#235).
type DataBoarAdapter struct {
	HeadSHA   string
	Inventory kpinventory.Document
	Privacy   kpprivacy.Config
}

func (a *DataBoarAdapter) Name() string { return DataBoarToolName }

func (a *DataBoarAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	cfg := a.Privacy
	if cfg.Resolve.LookPath == nil && cfg.Resolve.Getenv == nil {
		cfg.Resolve = privacyResolverForHostBin(binPath)
	}
	cfg.Inventory = a.Inventory
	cfg.HeadSHA = adapterHeadSHA(a.HeadSHA)
	res, err := kpprivacy.RunPrivacyAdapter(ctx, root, entry, cfg)
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	out := Result{
		Coverage:       res.Tool.Coverage,
		CoverageReason: privacyCoverageReason(res.Diagnostic),
		Findings:       res.Findings,
		Version:        res.Tool.Version,
		Digest:         res.Tool.Digest,
	}
	if res.Tool.Coverage != kpreceipt.CoverageCompleted {
		out.Findings = nil
	}
	return out, nil
}

// privacyCoverageReason is the receipt field for kpprivacy.RunResult.Diagnostic.
// Absolute paths are dropped. The result is at most the schema maxLength.
func privacyCoverageReason(diag string) string {
	return kpreceipt.SanitizeIdentifierField(stripAbsolutePathFields(diag))
}

func stripAbsolutePathFields(s string) string {
	fields := strings.Fields(s)
	kept := make([]string, 0, len(fields))
	for _, field := range fields {
		if fieldHasAbsolutePath(field) {
			continue
		}
		kept = append(kept, field)
	}
	return strings.Join(kept, " ")
}

func fieldHasAbsolutePath(field string) bool {
	token := strings.Trim(field, `"'.,:;()[]`)
	if token == "" {
		return false
	}
	if filepath.IsAbs(token) {
		return true
	}
	for _, part := range strings.Split(token, "=") {
		if filepath.IsAbs(strings.Trim(part, `"'`)) {
			return true
		}
	}
	return false
}

func privacyResolverForHostBin(binPath string) kpprivacy.Resolver {
	return kpprivacy.Resolver{
		Getenv: func(key string) string {
			if key == kpprivacy.EnvDataBoarBin {
				return binPath
			}
			return os.Getenv(key)
		},
		LookPath: func(name string) (string, error) {
			if name == kpprivacy.ToolName {
				return binPath, nil
			}
			return "", os.ErrNotExist
		},
	}
}
