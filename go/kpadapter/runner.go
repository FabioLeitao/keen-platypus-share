package kpadapter

import (
	"context"
	"io"
	"sort"
	"strings"
	"sync"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpmodule"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// MaxParallelDefault is today's sequential behavior (#242).
const MaxParallelDefault = 1

// SuggestedMaxParallelLab is a documented operator hint for local runs (min(4, cores)); not the default.
const SuggestedMaxParallelLab = 4

// RunRequest inputs for a single adapter-plan execution.
type RunRequest struct {
	Root      string
	Inventory kpinventory.Document
	Plan      []kpinventory.ToolPlanEntry
	Snapshot  Snapshot
	ScanScope kpinventory.ScanScope
}

// Runner executes a tool plan with registered adapters and builds a run receipt.
type Runner struct {
	Adapters    map[string]Adapter
	Resolve     ToolResolver
	Timeout     time.Duration
	MaxParallel int
	// Warn receives pin-drift lines. Nil discards them.
	Warn io.Writer
}

// Run executes the plan and returns a receipt (validate with kpreceipt.ValidateRunReceipt).
func (r *Runner) Run(ctx context.Context, req RunRequest) (*kpreceipt.RunReceipt, error) {
	if r.Adapters == nil {
		r.Adapters = map[string]Adapter{}
	}
	timeout := r.Timeout
	if timeout <= 0 {
		timeout = DefaultAdapterTimeout
	}
	maxPar := r.MaxParallel
	if maxPar <= 0 {
		maxPar = MaxParallelDefault
	}
	runs := make([]toolRun, len(req.Plan))
	if maxPar == 1 {
		for i, entry := range req.Plan {
			runs[i] = r.runPlanEntry(ctx, req.Root, entry, timeout, req.ScanScope)
		}
	} else {
		r.runParallel(ctx, req.Root, req.Plan, timeout, maxPar, req.ScanScope, runs)
		sortToolRuns(runs)
	}
	receipt := buildReceipt(req.Inventory, req.Snapshot, runs)
	if maxPar > 1 {
		sortFindings(receipt.Findings)
	}
	return receipt, nil
}

func (r *Runner) runParallel(ctx context.Context, root string, plan []kpinventory.ToolPlanEntry, timeout time.Duration, maxPar int, scope kpinventory.ScanScope, runs []toolRun) {
	sem := make(chan struct{}, maxPar)
	var wg sync.WaitGroup
	for i, entry := range plan {
		if ctx.Err() != nil && entryHasWork(entry) {
			runs[i] = budgetSkippedRun(entry)
			continue
		}
		wg.Add(1)
		sem <- struct{}{}
		go func(i int, entry kpinventory.ToolPlanEntry) {
			defer wg.Done()
			defer func() { <-sem }()
			if ctx.Err() != nil && entryHasWork(entry) {
				runs[i] = budgetSkippedRun(entry)
				return
			}
			runs[i] = r.runPlanEntry(ctx, root, entry, timeout, scope)
		}(i, entry)
	}
	wg.Wait()
}

func entryHasWork(entry kpinventory.ToolPlanEntry) bool {
	return len(entry.SignalIDs) > 0
}

func (r *Runner) runPlanEntry(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, timeout time.Duration, scope kpinventory.ScanScope) toolRun {
	if ctx.Err() != nil && entryHasWork(entry) {
		return budgetSkippedRun(entry)
	}
	return r.runEntry(ctx, root, entry, timeout, scope)
}

func budgetSkippedRun(entry kpinventory.ToolPlanEntry) toolRun {
	record := kpreceipt.ToolRecord{
		Name:           entry.Adapter,
		SignalIDs:      entry.SignalIDs,
		Coverage:       kpreceipt.CoverageNotRun,
		CoverageReason: kpbudget.ExhaustedReason,
	}
	stampModule(&record, nil)
	return toolRun{Record: record}
}

func (r *Runner) runEntry(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, timeout time.Duration, scope kpinventory.ScanScope) toolRun {
	record := kpreceipt.ToolRecord{
		Name:      entry.Adapter,
		SignalIDs: entry.SignalIDs,
	}
	if len(entry.SignalIDs) == 0 {
		record.Coverage = kpreceipt.CoverageNotApplicable
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	adapter := r.Adapters[entry.Adapter]
	if adapter == nil {
		record.Coverage = kpreceipt.CoverageNotInstalled
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	if r.Resolve == nil {
		record.Coverage = kpreceipt.CoverageNotInstalled
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	binPath, digest, err := r.Resolve.Resolve(entry.Adapter)
	if err != nil {
		record.Coverage = kpreceipt.CoverageNotInstalled
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	record.Path = binPath
	record.Digest = digest

	runCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	result, err := adapter.Run(runCtx, root, entry, binPath)
	if err != nil && result.Coverage == kpreceipt.CoverageNotConfigured {
		record.Coverage = kpreceipt.CoverageNotConfigured
		if strings.TrimSpace(result.CoverageReason) != "" {
			record.CoverageReason = kpreceipt.SanitizeIdentifierField(result.CoverageReason)
		}
		record.Version = ensureToolVersion(ctx, entry.Adapter, binPath, result.Version)
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		if ctx.Err() != nil {
			record.CoverageReason = kpbudget.ExhaustedReason
		} else if strings.TrimSpace(result.CoverageReason) != "" {
			record.CoverageReason = kpreceipt.SanitizeIdentifierField(result.CoverageReason)
		} else {
			record.CoverageReason = adapterFailureReason(entry.Adapter, err)
		}
		record.Version = ensureToolVersion(ctx, entry.Adapter, binPath, result.Version)
		if record.Coverage == kpreceipt.CoverageFailed {
			record.CoverageReason = finalizeFailedCoverageReason(record.CoverageReason)
		}
		stampModule(&record, nil)
		return toolRun{Record: record}
	}
	record.Coverage = result.Coverage
	if result.CoverageReason != "" {
		record.CoverageReason = kpreceipt.SanitizeIdentifierField(result.CoverageReason)
	}
	record.Version = ensureToolVersion(ctx, entry.Adapter, binPath, result.Version)
	if record.Coverage == kpreceipt.CoverageCompleted && record.Version == "unknown" {
		record.Coverage = kpreceipt.CoverageFailed
		record.CoverageReason = kpreceipt.SanitizeIdentifierField(versionProbeFailedReason)
	}
	if record.Digest == "" && result.Digest != "" {
		record.Digest = result.Digest
	}
	findings := filterFindingsToScanScope(entry.Adapter, scope, result.Findings)
	if record.Coverage == kpreceipt.CoverageCompleted && len(findings) > 0 {
		var dropped int
		findings, dropped = normalizeAdapterFindings(root, findings)
		if dropped > 0 {
			record.Coverage = kpreceipt.CoverageFailed
			record.CoverageReason = findingPathsDroppedReason(dropped)
			findings = nil
		}
	}
	if record.Coverage != kpreceipt.CoverageCompleted {
		findings = nil
	}
	if record.Coverage == kpreceipt.CoverageFailed {
		record.CoverageReason = finalizeFailedCoverageReason(record.CoverageReason)
	}
	if record.Coverage == kpreceipt.CoverageCompleted {
		noteBootstrapPin(r.Warn, &record)
	}
	stampModule(&record, findings)
	return toolRun{Record: record, Findings: findings}
}

func stampModule(record *kpreceipt.ToolRecord, findings []kpreceipt.Finding) {
	mod, err := kpmodule.ModuleForAdapter(record.Name)
	if err != nil {
		return
	}
	record.Module = string(mod)
	for i := range findings {
		findings[i].Module = string(mod)
	}
}

func sortToolRuns(runs []toolRun) {
	sort.Slice(runs, func(i, j int) bool {
		return runs[i].Record.Name < runs[j].Record.Name
	})
}

func sortFindings(findings []kpreceipt.Finding) {
	sort.Slice(findings, func(i, j int) bool {
		if findings[i].Tool != findings[j].Tool {
			return findings[i].Tool < findings[j].Tool
		}
		if findings[i].Location.Path != findings[j].Location.Path {
			return findings[i].Location.Path < findings[j].Location.Path
		}
		return findings[i].Location.StartLine < findings[j].Location.StartLine
	})
}
