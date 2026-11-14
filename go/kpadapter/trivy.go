package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// TrivyToolName is the adapter id for Trivy misconfiguration scanning (config subcommand).
const TrivyToolName = "trivy"

// TrivyAdapter runs `trivy config` with JSON output (#232).
// Isolate with empty paths passes --config "" and --ignorefile "".
// Trivy 0.75.0 treats an empty string as "do not load the tree file".
type TrivyAdapter struct {
	HeadSHA    string
	Exec       ToolExec
	ScanScope  kpinventory.ScanScope
	Isolate    bool
	ConfigPath string
	IgnorePath string
}

func (a *TrivyAdapter) Name() string { return TrivyToolName }

func (a *TrivyAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	args := buildTrivyConfigArgs(a.ScanScope, a.Isolate, a.ConfigPath, a.IgnorePath)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeTrivyConfigFindings(stdout, adapterHeadSHA(a.HeadSHA))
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

func buildTrivyConfigArgs(scope kpinventory.ScanScope, isolate bool, configPath, ignorePath string) []string {
	args := []string{"config", "-f", "json", "--quiet"}
	if isolate {
		args = append(args, "--config", configPath, "--ignorefile", ignorePath)
	}
	args = append(args, ".")
	args = append(args, trivySkipDirArgs(scope)...)
	return args
}

type trivyReport struct {
	Results []trivyResult `json:"Results"`
}

type trivyResult struct {
	Target            string           `json:"Target"`
	Misconfigurations []trivyMisconfig `json:"Misconfigurations"`
}

type trivyMisconfig struct {
	ID            string `json:"ID"`
	Severity      string `json:"Severity"`
	Title         string `json:"Title"`
	CauseMetadata struct {
		StartLine int `json:"StartLine"`
		EndLine   int `json:"EndLine"`
	} `json:"CauseMetadata"`
}

func decodeTrivyConfigFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, nil
	}
	var doc trivyReport
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: trivy json: %w", err)
	}
	var findings []kpreceipt.Finding
	for _, res := range doc.Results {
		target := strings.TrimPrefix(strings.TrimSpace(res.Target), "./")
		for _, m := range res.Misconfigurations {
			if m.ID == "" {
				continue
			}
			path := target
			if path == "" {
				path = "."
			}
			start := m.CauseMetadata.StartLine
			end := m.CauseMetadata.EndLine
			if start < 1 {
				start = 1
			}
			if end < start {
				end = start
			}
			findings = append(findings, kpreceipt.Finding{
				RuleID:         m.ID,
				Tool:           TrivyToolName,
				Location:       kpreceipt.Location{Path: path, StartLine: start, EndLine: end, SnapshotSHA: snapshotSHA},
				ToolSeverity:   mapTrivySeverity(m.Severity),
				CandidateState: kpreceipt.CandidateSuspected,
			})
		}
	}
	return findings, nil
}

func mapTrivySeverity(raw string) string {
	switch strings.ToUpper(strings.TrimSpace(raw)) {
	case "CRITICAL", "HIGH":
		return "high"
	case "LOW":
		return "low"
	default:
		return "medium"
	}
}
