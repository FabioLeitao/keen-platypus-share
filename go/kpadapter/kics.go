package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// KicsToolName is the adapter id for IaC static analysis.
const KicsToolName = "kics"

// KicsAdapter runs kics scan with JSON report output (#232).
// ExcludeGitignore passes --exclude-gitignore. KICS 2.1.20 drops a
// Dockerfile that the tree's .gitignore names, and that flag brings it back.
// ConfigPath is the base kics-config file. A `# kics-scan disable=` comment
// in the scanned file still hides a query; 2.1.20 has no flag for it.
type KicsAdapter struct {
	HeadSHA          string
	Exec             ToolExec
	ScanScope        kpinventory.ScanScope
	ConfigPath       string
	ExcludeGitignore bool
}

func (a *KicsAdapter) Name() string { return KicsToolName }

func (a *KicsAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	outDir, err := os.MkdirTemp("", "kp-kics-*")
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	defer os.RemoveAll(outDir)

	args := buildKicsArgs(outDir, a.ConfigPath, a.ExcludeGitignore)
	execFn := toolExecOrDefault(a.Exec, nil)
	_, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	reportPath := filepath.Join(outDir, "results.json")
	raw, readErr := os.ReadFile(reportPath) //#nosec G304 -- reportPath = Join(KP temp outDir, "results.json"); fully KP-controlled
	if readErr != nil {
		if code != 0 {
			return Result{Coverage: kpreceipt.CoverageFailed}, nil
		}
		return Result{Coverage: kpreceipt.CoverageFailed}, fmt.Errorf("kp-adapter: kics: missing results.json")
	}
	findings, err := decodeKicsFindings(raw, root, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	coverage := kpreceipt.CoverageCompleted
	if code != 0 && len(findings) == 0 {
		coverage = kpreceipt.CoverageFailed
	}
	version := toolVersion(ctx, binPath, []string{"version"}, execFn, nil)
	return Result{Coverage: coverage, Findings: findings, Version: version}, nil
}

func buildKicsArgs(outputDir, configPath string, excludeGitignore bool) []string {
	args := []string{
		"scan",
		"-p", ".",
		"-o", outputDir,
		"--report-formats", "json",
		"--no-progress",
		"--silent",
	}
	if configPath != "" {
		args = append(args, "--config", configPath)
	}
	if excludeGitignore {
		args = append(args, "--exclude-gitignore")
	}
	return args
}

type kicsReport struct {
	Queries []kicsQuery `json:"queries"`
}

type kicsQuery struct {
	QueryID  string `json:"query_id"`
	Severity string `json:"severity"`
	Files    []struct {
		FileName string `json:"file_name"`
		Line     int    `json:"line"`
	} `json:"files"`
}

func decodeKicsFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, nil
	}
	var doc kicsReport
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: kics json: %w", err)
	}
	var findings []kpreceipt.Finding
	for _, q := range doc.Queries {
		if q.QueryID == "" {
			continue
		}
		for _, f := range q.Files {
			if f.FileName == "" {
				continue
			}
			rel, err := repoRelativePath(root, f.FileName)
			if err != nil {
				return nil, err
			}
			line := f.Line
			if line < 1 {
				line = 1
			}
			findings = append(findings, kpreceipt.Finding{
				RuleID:         q.QueryID,
				Tool:           KicsToolName,
				Location:       kpreceipt.Location{Path: rel, StartLine: line, EndLine: line, SnapshotSHA: snapshotSHA},
				ToolSeverity:   mapKicsSeverity(q.Severity),
				CandidateState: kpreceipt.CandidateSuspected,
			})
		}
	}
	return findings, nil
}

func mapKicsSeverity(raw string) string {
	switch raw {
	case "HIGH", "CRITICAL":
		return "high"
	case "LOW", "INFO":
		return "low"
	default:
		return "medium"
	}
}
