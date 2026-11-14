package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ZizmorToolName is the adapter id for GitHub Actions workflow static analysis.
const ZizmorToolName = "zizmor"

// ZizmorAdapter runs zizmor on .github/workflows when CI signals are present (#232).
type ZizmorAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
	// ConfigPath is the base zizmor.yml. NoConfig is set when that commit
	// has no file. The two are exclusive. Both empty means the tool may
	// discover a zizmor.yml in the tree.
	ConfigPath string
	NoConfig   bool
}

func (a *ZizmorAdapter) Name() string { return ZizmorToolName }

func (a *ZizmorAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	if !githubWorkflowsPresent(root) {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	args := buildZizmorArgs(zizmorWorkflowsArg(), a.ConfigPath, a.NoConfig)
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if zizmorToolFailed(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeZizmorFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, nil)
	return Result{Coverage: kpreceipt.CoverageCompleted, Findings: findings, Version: version}, nil
}

func githubWorkflowsPresent(root string) bool {
	st, err := os.Stat(filepath.Join(root, ".github", "workflows"))
	return err == nil && st.IsDir()
}

func zizmorWorkflowsArg() string {
	return ".github/workflows"
}

// FPCZizmorArgs returns argv matching kpcodereview.pas RunSection(..., 'zizmor', [Wf]).
func FPCZizmorArgs(workflowsDir string) []string {
	return []string{workflowsDir}
}

func buildZizmorArgs(workflowsDir, configPath string, noConfig bool) []string {
	args := FPCZizmorArgs(workflowsDir)
	args = append(args, "--format", "json-v1", "--no-exit-codes")
	if configPath != "" {
		args = append(args, "--config", configPath)
		return args
	}
	if noConfig {
		args = append(args, "--no-config")
	}
	return args
}

// zizmorToolFailed classifies exit codes when --no-exit-codes is set (0 success, 1 tool failure).
func zizmorToolFailed(code int) bool {
	return code < 0 || code != 0
}

type zizmorFinding struct {
	Ident          string `json:"ident"`
	Ignored        bool   `json:"ignored"`
	Determinations struct {
		Severity string `json:"severity"`
	} `json:"determinations"`
	Locations []zizmorLocation `json:"locations"`
}

type zizmorLocation struct {
	Symbolic struct {
		Key struct {
			Local struct {
				VerbatimPath string `json:"verbatim_path"`
			} `json:"Local"`
		} `json:"key"`
		Kind string `json:"kind"`
	} `json:"symbolic"`
	Concrete struct {
		Location struct {
			StartPoint struct {
				Row int `json:"row"`
			} `json:"start_point"`
			EndPoint struct {
				Row int `json:"row"`
			} `json:"end_point"`
		} `json:"location"`
	} `json:"concrete"`
}

func decodeZizmorFindings(stdout []byte, root string, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 || string(stdout) == "[]" {
		return nil, nil
	}
	var rows []zizmorFinding
	if err := json.Unmarshal(stdout, &rows); err != nil {
		return nil, fmt.Errorf("kp-adapter: zizmor json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(rows))
	for _, row := range rows {
		if row.Ignored || row.Ident == "" {
			continue
		}
		loc, ok := zizmorPrimaryLocation(row.Locations)
		if !ok {
			continue
		}
		path, err := zizmorRelPath(root, loc.Symbolic.Key.Local.VerbatimPath)
		if err != nil || path == "" {
			continue
		}
		start := loc.Concrete.Location.StartPoint.Row + 1
		end := loc.Concrete.Location.EndPoint.Row
		if end < start {
			end = start
		}
		if start < 1 {
			start = 1
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         row.Ident,
			Tool:           ZizmorToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: start, EndLine: end, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapZizmorSeverity(row.Determinations.Severity),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func zizmorPrimaryLocation(locs []zizmorLocation) (zizmorLocation, bool) {
	for _, loc := range locs {
		if strings.EqualFold(loc.Symbolic.Kind, "Primary") {
			return loc, true
		}
	}
	if len(locs) == 0 {
		return zizmorLocation{}, false
	}
	return locs[0], true
}

func zizmorRelPath(root, verbatim string) (string, error) {
	verbatim = strings.TrimSpace(verbatim)
	if verbatim == "" {
		return "", fmt.Errorf("empty path")
	}
	absRoot, err := filepath.Abs(root)
	if err != nil {
		return "", err
	}
	absPath := verbatim
	if !filepath.IsAbs(verbatim) {
		absPath = filepath.Join(absRoot, verbatim)
	}
	rel, err := filepath.Rel(absRoot, absPath)
	if err != nil {
		return "", err
	}
	if strings.HasPrefix(rel, "..") {
		return "", fmt.Errorf("outside root")
	}
	return filepath.ToSlash(filepath.Clean(rel)), nil
}

func mapZizmorSeverity(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "high":
		return "high"
	case "low", "informational":
		return "low"
	default:
		return "medium"
	}
}
