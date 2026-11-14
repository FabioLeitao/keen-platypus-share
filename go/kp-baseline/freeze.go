package kpbaseline

import (
	"errors"
	"fmt"
	"os"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ErrBaselineExists means the output baseline path already exists and --force was not set.
var ErrBaselineExists = errors.New("baseline_exists")

// FreezeSummary counts fingerprints added vs already present during freeze.
type FreezeSummary struct {
	Added     int
	Unchanged int
	Total     int
}

// BaselineEntryFromFinding builds one baseline row from a normalized finding.
func BaselineEntryFromFinding(f kpreceipt.Finding) (BaselineEntry, error) {
	fp, err := FingerprintFinding(f)
	if err != nil {
		return BaselineEntry{}, err
	}
	path, err := NormalizeFindingPath(f.Location.Path)
	if err != nil {
		return BaselineEntry{}, err
	}
	return BaselineEntry{
		Fingerprint: fp,
		RuleID:      f.RuleID,
		Tool:        f.Tool,
		Path:        path,
	}, nil
}

// PlanFreeze builds the baseline document to write at outPath. When the file exists and force
// is false, returns ErrBaselineExists. updatedAt is written as RFC3339 UTC Z on the document.
// When mergeFromRef is non-nil, its findings are merged instead of reading outPath from disk
// (trust-model B: baseline at the trusted ref, not the working tree).
func PlanFreeze(outPath string, force bool, findings []kpreceipt.Finding, updatedAt time.Time, mergeFromRef *BaselineFile) (*BaselineFile, FreezeSummary, error) {
	updatedAt = updatedAt.UTC()
	entries, err := entriesFromFindings(findings)
	if err != nil {
		return nil, FreezeSummary{}, err
	}
	var existing *BaselineFile
	if mergeFromRef != nil {
		existing = mergeFromRef
	}
	if _, err := os.Stat(outPath); err == nil {
		if !force {
			return nil, FreezeSummary{}, ErrBaselineExists
		}
		if existing == nil {
			f, err := os.Open(outPath) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
			if err != nil {
				return nil, FreezeSummary{}, err
			}
			defer f.Close()
			existing, err = ParseBaseline(f)
			if err != nil {
				return nil, FreezeSummary{}, fmt.Errorf("existing baseline: %w", err)
			}
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, FreezeSummary{}, err
	}
	merged, summary := mergeBaselineEntries(existing, entries)
	merged.SchemaVersion = "1.0"
	merged.Mission = missionCodeSecurity
	merged.UpdatedAt = updatedAt.Format("2006-01-02T15:04:05Z")
	return merged, summary, nil
}

func entriesFromFindings(findings []kpreceipt.Finding) ([]BaselineEntry, error) {
	out := make([]BaselineEntry, 0, len(findings))
	seen := make(map[string]int, len(findings))
	for i, f := range findings {
		ent, err := BaselineEntryFromFinding(f)
		if err != nil {
			return nil, fmt.Errorf("findings[%d]: %w", i, err)
		}
		if prev, ok := seen[ent.Fingerprint]; ok {
			return nil, fmt.Errorf("findings[%d].fingerprint duplicates findings[%d]", i, prev)
		}
		seen[ent.Fingerprint] = i
		out = append(out, ent)
	}
	return out, nil
}

func mergeBaselineEntries(existing *BaselineFile, incoming []BaselineEntry) (*BaselineFile, FreezeSummary) {
	byFP := make(map[string]BaselineEntry)
	if existing != nil {
		for _, e := range existing.Findings {
			byFP[e.Fingerprint] = e
		}
	}
	var summary FreezeSummary
	for _, e := range incoming {
		if _, ok := byFP[e.Fingerprint]; ok {
			summary.Unchanged++
		} else {
			summary.Added++
			byFP[e.Fingerprint] = e
		}
	}
	out := &BaselineFile{Findings: make([]BaselineEntry, 0, len(byFP))}
	for _, e := range byFP {
		out.Findings = append(out.Findings, e)
	}
	summary.Total = len(out.Findings)
	return out, summary
}
