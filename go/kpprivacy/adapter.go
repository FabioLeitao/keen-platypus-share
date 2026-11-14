package kpprivacy

import (
	"context"
	"os"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// RunResult is the normalized privacy adapter outcome before receipt assembly.
type RunResult struct {
	Tool       kpreceipt.ToolRecord
	Findings   []kpreceipt.Finding
	Diagnostic string
	SessionID  string
}

// Config hooks binary resolution and subprocess probes (hermetic tests).
type Config struct {
	Resolve                  Resolver
	Exec                     BoarExec
	Inventory                kpinventory.Document
	ScopedPaths              []string
	Scan                     ScanConfig
	WorkDir                  string // when empty, a temp dir is created and removed after the scan
	HeadSHA                  string // receipt location.snapshot_sha
	TrustedRef               string // when set, manifest paths come from this ref (#271)
	AllowWorkingTreeManifest bool   // local dev only: read .kp-synthetic-data from the checkout (#273 C1)
}

// RunPrivacyAdapter resolves data-boar, probes --export-l1, runs a scoped filesystem scan, and captures the session id.
func RunPrivacyAdapter(ctx context.Context, repoRoot string, entry kpinventory.ToolPlanEntry, cfg Config) (RunResult, error) {
	record := kpreceipt.ToolRecord{
		Name:      ToolName,
		SignalIDs: entry.SignalIDs,
	}
	if len(entry.SignalIDs) == 0 {
		record.Coverage = kpreceipt.CoverageNotApplicable
		return RunResult{Tool: record}, nil
	}
	resolver := cfg.Resolve
	if resolver.LookPath == nil && resolver.Getenv == nil {
		resolver = DefaultResolver()
	}
	binPath, digest, err := resolver.Resolve()
	if err != nil {
		record.Coverage = kpreceipt.CoverageNotInstalled
		return RunResult{
			Tool:       record,
			Diagnostic: MissingBinaryError().Error(),
		}, nil
	}
	record.Path = binPath
	record.Digest = digest

	if !SupportsExportL1(ctx, binPath, cfg.Exec) {
		record.Coverage = kpreceipt.CoverageNotInstalled
		return RunResult{
			Tool: record,
			Diagnostic: "kp-privacy: installed data-boar does not support --export-l1 " +
				"(metadata-only export required for class+location findings; upgrade Data Boar)",
		}, nil
	}

	version := probeVersion(ctx, binPath, cfg.Exec)
	record.Version = version

	scoped := cfg.ScopedPaths
	if len(scoped) == 0 {
		scoped = scopedPathsFromInventory(cfg.Inventory, entry.SignalIDs)
	}
	if len(scoped) == 0 {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			Diagnostic: "kp-privacy: no scoped data paths for inventory signals",
		}, nil
	}
	if err := validateScopedPaths(repoRoot, scoped); err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{Tool: record, Diagnostic: err.Error()}, nil
	}

	workDir, removeWorkDir, err := allocWorkDir(cfg.WorkDir)
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{Tool: record, Diagnostic: err.Error()}, nil
	}
	if removeWorkDir {
		defer os.RemoveAll(workDir)
	}

	session, err := runDataBoarScan(ctx, binPath, workDir, repoRoot, scoped, cfg.Scan)
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			Findings:   nil,
			Diagnostic: err.Error(),
		}, nil
	}

	snapshotSHA := strings.TrimSpace(cfg.HeadSHA)
	if snapshotSHA == "" {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			SessionID:  session,
			Diagnostic: "kp-privacy: missing head snapshot sha for findings",
		}, nil
	}

	l1JSON, err := runExportL1(ctx, binPath, session, workDir, cfg.Scan)
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			SessionID:  session,
			Findings:   nil,
			Diagnostic: err.Error(),
		}, nil
	}
	loader := manifestLoaderFor(repoRoot, cfg.TrustedRef, cfg.AllowWorkingTreeManifest)
	syntheticGlobs, err := loader.LoadSyntheticGlobs()
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			SessionID:  session,
			Diagnostic: err.Error(),
		}, nil
	}
	findings, err := findingsFromL1(l1JSON, repoRoot, snapshotSHA, syntheticGlobs)
	if err != nil {
		record.Coverage = kpreceipt.CoverageFailed
		return RunResult{
			Tool:       record,
			SessionID:  session,
			Findings:   nil,
			Diagnostic: err.Error(),
		}, nil
	}

	record.Coverage = kpreceipt.CoverageCompleted
	return RunResult{
		Tool:       record,
		SessionID:  session,
		Findings:   findings,
		Diagnostic: loader.SuccessDiagnostic(),
	}, nil
}

func allocWorkDir(override string) (path string, remove bool, err error) {
	if override != "" {
		return override, false, nil
	}
	path, err = os.MkdirTemp("", "kp-privacy-boar-*")
	if err != nil {
		return "", false, err
	}
	return path, true, nil
}

func probeVersion(ctx context.Context, binPath string, exec BoarExec) string {
	if exec == nil {
		exec = defaultBoarExec
	}
	out, _, err := exec(ctx, binPath, []string{"--version"})
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}
