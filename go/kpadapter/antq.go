package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// AntqToolName is the adapter id for Clojure dependency freshness (antq).
const AntqToolName = "antq"

// AntqAdapter runs antq with JSON reporter (#232).
type AntqAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
}

func (a *AntqAdapter) Name() string { return AntqToolName }

func (a *AntqAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	args := buildAntqArgs()
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeAntqFindings(stdout, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	coverage := kpreceipt.CoverageCompleted
	if code != 0 && len(findings) == 0 {
		coverage = kpreceipt.CoverageFailed
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, nil)
	return Result{Coverage: coverage, Findings: findings, Version: version}, nil
}

func buildAntqArgs() []string {
	return []string{"--reporter=json", "--no-changes"}
}

type antqRow struct {
	File          string `json:"file"`
	Name          string `json:"name"`
	Version       string `json:"version"`
	LatestVersion string `json:"latest-version"`
}

func decodeAntqFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 || string(stdout) == "[]" {
		return nil, nil
	}
	var rows []antqRow
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: antq json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	for _, r := range rows {
		if r.Name == "" || r.File == "" {
			return nil, fmt.Errorf("kp-adapter: antq json: incomplete row")
		}
		path := filepath.ToSlash(filepath.Clean(r.File))
		path = strings.TrimPrefix(path, "./")
		ruleID := fmt.Sprintf("outdated@%s", r.Name)
		findings = append(findings, kpreceipt.Finding{
			RuleID:         ruleID,
			Tool:           AntqToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: 1, EndLine: 1, SnapshotSHA: snapshotSHA},
			ToolSeverity:   "medium",
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}
