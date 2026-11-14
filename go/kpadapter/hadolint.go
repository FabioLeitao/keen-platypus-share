package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// HadolintToolName is the adapter id for Dockerfile linting.
const HadolintToolName = "hadolint"

// HadolintAdapter runs hadolint on Dockerfiles via find (#232).
// ConfigPath is the base config. DisableIgnorePragma turns off
// `# hadolint ignore=`, which 2.15.1 honors inside the Dockerfile.
type HadolintAdapter struct {
	HeadSHA             string
	Exec                ToolExec
	FindPath            string
	ScanScope           kpinventory.ScanScope
	ConfigPath          string
	DisableIgnorePragma bool
}

func (a *HadolintAdapter) Name() string { return HadolintToolName }

func (a *HadolintAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	findBin := a.FindPath
	if findBin == "" {
		var err error
		findBin, err = exec.LookPath("find")
		if err != nil {
			return Result{Coverage: kpreceipt.CoverageFailed}, fmt.Errorf("kp-adapter: hadolint: find not on PATH")
		}
	}
	runBin, args := buildHadolintFindArgs(root, findBin, binPath, a.ScanScope, a.ConfigPath, a.DisableIgnorePragma)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, runBin, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeHadolintFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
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

func buildHadolintFindArgs(root, findBin, hadolintBin string, scope kpinventory.ScanScope, configPath string, disablePragma bool) (string, []string) {
	pred := []string{"(", "-iname", "dockerfile", "-o", "-iname", "dockerfile.*", ")", "-type", "f"}
	tail := []string{"-exec", hadolintBin}
	if configPath != "" {
		tail = append(tail, "--config", configPath)
	}
	if disablePragma {
		tail = append(tail, "--disable-ignore-pragma")
	}
	tail = append(tail, "--format", "json", "{}", "+")
	return findBin, findWithPrune(root, scope, pred, tail)
}

type hadolintIssue struct {
	Code  string `json:"code"`
	File  string `json:"file"`
	Line  int    `json:"line"`
	Level string `json:"level"`
}

func decodeHadolintFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 || string(stdout) == "[]" {
		return nil, nil
	}
	var rows []hadolintIssue
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: hadolint json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	for _, r := range rows {
		if r.Code == "" || r.File == "" {
			return nil, fmt.Errorf("kp-adapter: hadolint json: incomplete row")
		}
		rel, err := repoRelativePath(root, r.File)
		if err != nil {
			return nil, err
		}
		line := r.Line
		if line < 1 {
			line = 1
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         r.Code,
			Tool:           HadolintToolName,
			Location:       kpreceipt.Location{Path: rel, StartLine: line, EndLine: line, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapHadolintLevel(r.Level),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapHadolintLevel(level string) string {
	switch level {
	case "error":
		return "high"
	case "info":
		return "low"
	default:
		return "medium"
	}
}
