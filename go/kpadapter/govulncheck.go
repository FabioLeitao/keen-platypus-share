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

// GovulncheckToolName is the adapter id for Go vulnerability reachability.
const GovulncheckToolName = "govulncheck"

// GovulncheckAdapter runs govulncheck with JSON stream output (#232).
type GovulncheckAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
}

func (a *GovulncheckAdapter) Name() string { return GovulncheckToolName }

func (a *GovulncheckAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	goMod := filepath.Join(root, "go.mod")
	if _, err := os.Stat(goMod); err != nil {
		if os.IsNotExist(err) {
			reason := govulncheckNoGoModReason
			if nestedGoMod(root) {
				reason = govulncheckNoRootGoModReason
			}
			return Result{
				Coverage:       kpreceipt.CoverageFailed,
				CoverageReason: kpreceipt.SanitizeIdentifierField(reason),
			}, nil
		}
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	args := buildGovulncheckArgs()
	execFn := toolExecOrDefault(a.Exec, nil)
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeGovulncheckFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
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

func buildGovulncheckArgs() []string {
	return []string{"-format=json", "./..."}
}

// nestedGoMod reports whether root holds a regular go.mod below the root directory.
// The walk stops at the first match. A symlink or a walk error does not count.
func nestedGoMod(root string) bool {
	found := false
	err := filepath.WalkDir(root, func(path string, d os.DirEntry, walkErr error) error {
		if walkErr != nil {
			return walkErr
		}
		if d.Type()&os.ModeSymlink != 0 {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if d.IsDir() || d.Name() != "go.mod" || !d.Type().IsRegular() {
			return nil
		}
		rel, relErr := filepath.Rel(root, path)
		if relErr != nil || !filepath.IsLocal(rel) || rel == "go.mod" {
			return nil
		}
		found = true
		return filepath.SkipAll
	})
	if err != nil {
		return false
	}
	return found
}

type govulncheckFinding struct {
	OSV          string `json:"osv"`
	FixedVersion string `json:"fixed_version"`
	Trace        []govulncheckFrame
}

type govulncheckFrame struct {
	Position struct {
		Filename string `json:"filename"`
		Line     int    `json:"line"`
	} `json:"position"`
}

func decodeGovulncheckFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	var findings []kpreceipt.Finding
	err := parseJSONStream(stdout, func(obj map[string]json.RawMessage) error {
		raw, ok := obj["finding"]
		if !ok {
			return nil
		}
		var f govulncheckFinding
		if err := json.Unmarshal(raw, &f); err != nil {
			return fmt.Errorf("kp-adapter: govulncheck finding: %w", err)
		}
		if f.OSV == "" {
			return fmt.Errorf("kp-adapter: govulncheck finding: missing osv")
		}
		path, start, end := govulncheckLocation(root, f.Trace)
		if path == "" {
			path = "."
			start, end = 1, 1
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         f.OSV,
			Tool:           GovulncheckToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: start, EndLine: end, SnapshotSHA: snapshotSHA},
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
		})
		return nil
	})
	if err != nil {
		return nil, err
	}
	return findings, nil
}

func govulncheckLocation(root string, trace []govulncheckFrame) (path string, start int, end int) {
	for _, fr := range trace {
		if fr.Position.Filename == "" {
			continue
		}
		rel, err := repoRelativePath(root, fr.Position.Filename)
		if err != nil {
			continue
		}
		line := fr.Position.Line
		if line < 1 {
			line = 1
		}
		return rel, line, line
	}
	return "", 0, 0
}
