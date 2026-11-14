package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// RuffToolName is the adapter id for Python ruff checks.
const RuffToolName = "ruff"

// RuffAdapter runs ruff with kp-code-review argv parity (#232).
// Isolate is set for an untrusted review (a base ref is known). TrustedConfig
// is a file copied from that ref; it is never a path inside the working tree.
type RuffAdapter struct {
	HeadSHA       string
	Target        string
	Exec          ToolExec
	ScanScope     kpinventory.ScanScope
	Isolate       bool
	TrustedConfig string
}

func (a *RuffAdapter) Name() string { return RuffToolName }

func (a *RuffAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	target := a.scanTarget(root)
	args := buildRuffArgs(target, a.ScanScope, a.Isolate, a.TrustedConfig)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeRuffFindings(stdout, adapterHeadSHA(a.HeadSHA))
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

func (a *RuffAdapter) scanTarget(root string) string {
	if a.Target != "" {
		return a.Target
	}
	return "."
}

// FPCRuffCheckArgs returns argv matching kpcodereview.pas RunSection(..., 'ruff', ['check', Target]).
func FPCRuffCheckArgs(target string) []string {
	return []string{"check", target}
}

func buildRuffArgs(target string, scope kpinventory.ScanScope, isolate bool, trustedConfig string) []string {
	// ruff 0.16.10 exits 2 when --isolated and --config are both set.
	// A trusted file replaces discovery on its own. --isolated is only for a
	// base ref that has no ruff config, so the working tree cannot supply one.
	var args []string
	switch {
	case trustedConfig != "":
		args = []string{"check", "--config", trustedConfig, target}
	case isolate:
		args = []string{"check", "--isolated", target}
	default:
		args = FPCRuffCheckArgs(target)
	}
	args = append(args, "--no-cache", "--output-format", "json")
	for _, ex := range scope.RuffExtendExclude() {
		args = append(args, "--extend-exclude", ex)
	}
	return args
}

type ruffViolation struct {
	Code     string `json:"code"`
	Filename string `json:"filename"`
	Location struct {
		Row int `json:"row"`
	} `json:"location"`
	EndLocation struct {
		Row int `json:"row"`
	} `json:"end_location"`
}

func decodeRuffFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 || string(stdout) == "[]" {
		return nil, nil
	}
	var rows []ruffViolation
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: ruff json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	for _, r := range rows {
		if r.Code == "" || r.Filename == "" {
			return nil, fmt.Errorf("kp-adapter: ruff json: incomplete row")
		}
		start := r.Location.Row
		end := r.EndLocation.Row
		if start < 1 {
			start = 1
		}
		if end < start {
			end = start
		}
		path := filepath.ToSlash(filepath.Clean(r.Filename))
		path = strings.TrimPrefix(path, "./")
		findings = append(findings, kpreceipt.Finding{
			RuleID:         r.Code,
			Tool:           RuffToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: start, EndLine: end, SnapshotSHA: snapshotSHA},
			ToolSeverity:   "medium",
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

// BanditToolName is the adapter id for Python bandit checks.
const BanditToolName = "bandit"

// BanditAdapter runs bandit with kp-code-review argv parity (#232).
type BanditAdapter struct {
	HeadSHA    string
	Target     string
	Exec       ToolExec
	ScanScope  kpinventory.ScanScope
	TrustedIni string
}

func (a *BanditAdapter) Name() string { return BanditToolName }

func (a *BanditAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	target := a.scanTarget(root)
	args := buildBanditArgs(target, a.ScanScope, a.TrustedIni)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeBanditFindings(stdout, adapterHeadSHA(a.HeadSHA))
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

func (a *BanditAdapter) scanTarget(root string) string {
	if a.Target != "" {
		return a.Target
	}
	return "."
}

// FPCBanditArgs returns argv matching kpcodereview.pas RunSection(..., 'bandit', ['-r', '-q', Target]).
func FPCBanditArgs(target string) []string {
	return []string{"-r", "-q", target}
}

func buildBanditArgs(target string, scope kpinventory.ScanScope, trustedIni string) []string {
	args := FPCBanditArgs(target)
	args = append(args, "-f", "json")
	if trustedIni != "" {
		args = append(args, "--ini", trustedIni)
	}
	if ex := scope.BanditExcludeArg(); ex != "" {
		args = append(args, "-x", ex)
	}
	return args
}

type banditJSON struct {
	Results []banditResult `json:"results"`
}

type banditResult struct {
	TestID        string `json:"test_id"`
	Filename      string `json:"filename"`
	LineNumber    int    `json:"line_number"`
	IssueSeverity string `json:"issue_severity"`
}

func decodeBanditFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, nil
	}
	var doc banditJSON
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: bandit json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(doc.Results))
	for _, r := range doc.Results {
		if r.TestID == "" || r.Filename == "" {
			return nil, fmt.Errorf("kp-adapter: bandit json: incomplete row")
		}
		line := r.LineNumber
		if line < 1 {
			line = 1
		}
		path := filepath.ToSlash(filepath.Clean(r.Filename))
		path = strings.TrimPrefix(path, "./")
		findings = append(findings, kpreceipt.Finding{
			RuleID:         r.TestID,
			Tool:           BanditToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: line, EndLine: line, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapBanditSeverity(r.IssueSeverity),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapBanditSeverity(raw string) string {
	switch strings.ToUpper(strings.TrimSpace(raw)) {
	case "HIGH":
		return "high"
	case "LOW":
		return "low"
	default:
		return "medium"
	}
}

// ShellcheckToolName is the adapter id for shell script linting.
const ShellcheckToolName = "shellcheck"

// ShellcheckAdapter runs shellcheck via find -exec (directory targets), matching FPC (#232).
type ShellcheckAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	FindPath  string
	ScanScope kpinventory.ScanScope
	// Norc is set when a base ref is known and that commit has no
	// .shellcheckrc. RCFile is the copy of the base file. The two are exclusive.
	Norc   bool
	RCFile string
}

func (a *ShellcheckAdapter) Name() string { return ShellcheckToolName }

func (a *ShellcheckAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	findBin := a.FindPath
	if findBin == "" {
		var err error
		findBin, err = exec.LookPath("find")
		if err != nil {
			return Result{Coverage: kpreceipt.CoverageFailed}, fmt.Errorf("kp-adapter: shellcheck: find not on PATH")
		}
	}
	runBin, args := buildShellcheckFindArgs(root, findBin, binPath, a.ScanScope, a.Norc, a.RCFile)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, runBin, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeShellcheckFindings(root, stdout, adapterHeadSHA(a.HeadSHA))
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

// FPCShellcheckFindArgs matches kpcodereview.pas find -exec shellcheck branch for a directory target.
func FPCShellcheckFindArgs(root, shellcheckBin string) []string {
	return []string{
		root, "(", "-name", "*.sh", "-o", "-name", "*.bash", ")",
		"-type", "f", "-exec", shellcheckBin, "{}", "+",
	}
}

func shellcheckTrustFlags(norc bool, rcfile string) []string {
	if rcfile != "" {
		return []string{"--rcfile=" + rcfile}
	}
	if norc {
		return []string{"--norc"}
	}
	return nil
}

func buildShellcheckFindArgs(root, findBin, shellcheckBin string, scope kpinventory.ScanScope, norc bool, rcfile string) (bin string, args []string) {
	pred := []string{"(", "-name", "*.sh", "-o", "-name", "*.bash", ")", "-type", "f"}
	tail := []string{"-exec", shellcheckBin, "--format=json"}
	tail = append(tail, shellcheckTrustFlags(norc, rcfile)...)
	tail = append(tail, "{}", "+")
	return findBin, findWithPrune(root, scope, pred, tail)
}

type shellcheckIssue struct {
	File    string `json:"file"`
	Line    int    `json:"line"`
	EndLine int    `json:"endLine"`
	Level   string `json:"level"`
	Code    int    `json:"code"`
}

func decodeShellcheckFindings(root string, stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 || string(stdout) == "[]" {
		return nil, nil
	}
	var rows []shellcheckIssue
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: shellcheck json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	for _, r := range rows {
		if r.File == "" || r.Code == 0 {
			return nil, fmt.Errorf("kp-adapter: shellcheck json: incomplete row")
		}
		start := r.Line
		end := r.EndLine
		if start < 1 {
			start = 1
		}
		if end < start {
			end = start
		}
		path, err := repoRelativePath(root, r.File)
		if err != nil {
			return nil, fmt.Errorf("kp-adapter: shellcheck path: %w", err)
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         fmt.Sprintf("SC%d", r.Code),
			Tool:           ShellcheckToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: start, EndLine: end, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapShellcheckLevel(r.Level),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapShellcheckLevel(level string) string {
	switch strings.ToLower(strings.TrimSpace(level)) {
	case "error":
		return "high"
	case "info":
		return "low"
	default:
		return "medium"
	}
}
