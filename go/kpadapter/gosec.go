package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"strconv"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// GosecToolName is the adapter id for Go static analysis.
const GosecToolName = "gosec"

// GosecAdapter runs gosec with JSON stdout (#232).
type GosecAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
}

func (a *GosecAdapter) Name() string { return GosecToolName }

func (a *GosecAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	args := buildGosecArgs()
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeGosecFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	coverage := kpreceipt.CoverageCompleted
	if code != 0 && len(findings) == 0 {
		coverage = kpreceipt.CoverageFailed
	}
	version := toolVersion(ctx, binPath, []string{"-version"}, execFn, nil)
	return Result{Coverage: coverage, Findings: findings, Version: version}, nil
}

func buildGosecArgs() []string {
	return []string{"-fmt=json", "-stdout", "-quiet", "./..."}
}

type gosecReport struct {
	Issues []gosecIssue `json:"Issues"`
}

type gosecIssue struct {
	Severity string `json:"severity"`
	RuleID   string `json:"rule_id"`
	File     string `json:"file"`
	Line     string `json:"line"`
	Column   string `json:"column"`
}

func decodeGosecFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, nil
	}
	var doc gosecReport
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: gosec json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(doc.Issues))
	for _, iss := range doc.Issues {
		if iss.RuleID == "" || iss.File == "" {
			return nil, fmt.Errorf("kp-adapter: gosec json: incomplete row")
		}
		rel, err := repoRelativePath(root, iss.File)
		if err != nil {
			return nil, err
		}
		line, _ := strconv.Atoi(strings.TrimSpace(iss.Line))
		if line < 1 {
			line = 1
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         iss.RuleID,
			Tool:           GosecToolName,
			Location:       kpreceipt.Location{Path: rel, StartLine: line, EndLine: line, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapGosecSeverity(iss.Severity),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapGosecSeverity(raw string) string {
	switch strings.ToUpper(strings.TrimSpace(raw)) {
	case "HIGH":
		return "high"
	case "LOW":
		return "low"
	default:
		return "medium"
	}
}
