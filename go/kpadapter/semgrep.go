package kpadapter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// SemgrepNotConfiguredReason tells the operator how to finish semgrep coverage.
// The standard path is an operator bundle passed with --offline-bundle. Rules that
// ship inside the scanned repository are not an equivalent path.
const SemgrepNotConfiguredReason = "semgrep not configured: pass --offline-bundle (operator bundle, MANIFEST.sha256 verified). Target-repo rules are not an equivalent path."

// SemgrepToolName is the adapter id used in inventory plans and receipts.
const SemgrepToolName = "semgrep"

// SemgrepExec runs semgrep (injectable for hermetic tests).
type SemgrepExec = ToolExec

// SemgrepAdapter runs vendored, manifest-pinned rules only (#232).
type SemgrepAdapter struct {
	HeadSHA   string
	RulesRoot string
	Exec      SemgrepExec
	ScanScope kpinventory.ScanScope
	// IgnoreTree passes --x-ignore-semgrepignore-files. Measured on semgrep
	// 1.180.0: a sibling .semgrepignore is still read when --config points
	// at vendored rules, and that flag is what stops it. Excludes are the
	// positive patterns from the base .semgrepignore. A nosemgrep comment
	// in the file is still the file text.
	IgnoreTree bool
	Excludes   []string
	// BaseIgnoreNegation is set when the base .semgrepignore contains a
	// '!' line. --exclude cannot express that un-ignore, so the scan does
	// not run.
	BaseIgnoreNegation bool
}

func (a *SemgrepAdapter) Name() string { return SemgrepToolName }

func (a *SemgrepAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	if a.BaseIgnoreNegation {
		return Result{
			Coverage:       kpreceipt.CoverageFailed,
			CoverageReason: "semgrep: base .semgrepignore has a negation; scan not run",
		}, nil
	}
	rulesRoot := a.RulesRoot
	if rulesRoot == "" {
		rulesRoot = filepath.Join(root, "rules")
	}
	manifestPath := filepath.Join(rulesRoot, rulesManifestName)
	if _, statErr := os.Stat(manifestPath); statErr != nil {
		if errors.Is(statErr, os.ErrNotExist) && rulesRootIsTargetDefault(root, rulesRoot) {
			return Result{
				Coverage:       kpreceipt.CoverageNotConfigured,
				CoverageReason: SemgrepNotConfiguredReason,
			}, statErr
		}
		return Result{
			Coverage:       kpreceipt.CoverageFailed,
			CoverageReason: semgrepRulesFailureReason(),
		}, statErr
	}
	if err := verifyRulesManifest(rulesRoot); err != nil {
		return Result{
			Coverage:       kpreceipt.CoverageFailed,
			CoverageReason: semgrepRulesFailureReason(),
		}, err
	}
	configDir := filepath.Join(rulesRoot, "semgrep")
	args := buildSemgrepArgs(configDir, a.ScanScope, a.IgnoreTree, a.Excludes)
	if err := validateSemgrepArgv(args); err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	extra := semgrepForcedEnv()
	execFn := toolExecOrDefault(a.Exec, extra)
	stdout, stderr, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	combined := append(stdout, stderr...)
	if semgrepExecutionFailed(code, combined) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeSemgrepFindings(stdout, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	coverage := kpreceipt.CoverageCompleted
	if code != 0 && len(findings) == 0 {
		coverage = kpreceipt.CoverageFailed
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, extra)
	return Result{
		Coverage: coverage,
		Findings: findings,
		Version:  version,
	}, nil
}

func buildSemgrepArgs(configDir string, scope kpinventory.ScanScope, ignoreTree bool, excludes []string) []string {
	args := []string{
		"scan",
		"--metrics=off",
		"--json",
		"--config", configDir,
	}
	if ignoreTree {
		args = append(args, "--x-ignore-semgrepignore-files")
	}
	for _, pattern := range excludes {
		args = append(args, "--exclude="+pattern)
	}
	args = append(args, ".")
	args = append(args, scope.SemgrepExcludeArgs()...)
	return args
}

func validateSemgrepArgv(args []string) error {
	for _, a := range args {
		if a == "auto" {
			return fmt.Errorf("kp-adapter: semgrep: forbidden --config auto")
		}
		if strings.HasPrefix(a, "p/") {
			return fmt.Errorf("kp-adapter: semgrep: forbidden registry pack %q", a)
		}
		if strings.Contains(a, "--config=auto") {
			return fmt.Errorf("kp-adapter: semgrep: forbidden auto config")
		}
	}
	return nil
}

func semgrepForcedEnv() []string {
	return []string{
		"SEMGREP_SEND_METRICS=off",
		"SEMGREP_VERSION_CHECK=0",
		"SEMGREP_APP_TOKEN=",
	}
}

func semgrepExecutionFailed(code int, combined []byte) bool {
	if scannerFailedExit(code) {
		return true
	}
	text := string(combined)
	return strings.Contains(text, "\n[ERROR]") || strings.Contains(text, "[ERROR]:")
}

type semgrepOutput struct {
	Results []semgrepResult `json:"results"`
}

type semgrepResult struct {
	CheckID string `json:"check_id"`
	Path    string `json:"path"`
	Start   struct {
		Line int `json:"line"`
		Col  int `json:"col,omitempty"`
	} `json:"start"`
	End struct {
		Line int `json:"line"`
		Col  int `json:"col,omitempty"`
	} `json:"end"`
	Extra struct {
		Severity string `json:"severity"`
		Message  string `json:"message,omitempty"`
	} `json:"extra"`
}

func decodeSemgrepFindings(stdout []byte, snapshotSHA string) ([]kpreceipt.Finding, error) {
	var out semgrepOutput
	if err := json.Unmarshal(stdout, &out); err != nil {
		return nil, fmt.Errorf("kp-adapter: semgrep json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(out.Results))
	for _, r := range out.Results {
		if r.CheckID == "" || r.Path == "" {
			return nil, fmt.Errorf("kp-adapter: semgrep json: incomplete result")
		}
		start := r.Start.Line
		end := r.End.Line
		if start < 1 {
			start = 1
		}
		if end < start {
			end = start
		}
		path := filepath.ToSlash(filepath.Clean(r.Path))
		path = strings.TrimPrefix(path, "./")
		findings = append(findings, kpreceipt.Finding{
			RuleID: r.CheckID,
			Tool:   SemgrepToolName,
			Location: kpreceipt.Location{
				Path:        path,
				StartLine:   start,
				EndLine:     end,
				SnapshotSHA: snapshotSHA,
			},
			ToolSeverity:   mapSemgrepSeverity(r.Extra.Severity),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapSemgrepSeverity(raw string) string {
	switch strings.ToUpper(strings.TrimSpace(raw)) {
	case "ERROR", "HIGH", "CRITICAL":
		return "high"
	case "INFO", "LOW":
		return "low"
	default:
		return "medium"
	}
}

func rulesRootIsTargetDefault(root, rulesRoot string) bool {
	return filepath.Clean(rulesRoot) == filepath.Clean(filepath.Join(root, "rules"))
}

func semgrepRulesFailureReason() string {
	return kpreceipt.SanitizeIdentifierField("semgrep rules manifest invalid")
}
