package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// GrypeToolName is the adapter id for filesystem SCA.
const GrypeToolName = "grype"

// GrypeAdapter runs grype against the target directory. Tests inject ToolExec.
// A live binary is not part of this slice. GRYPE_DB_AUTO_UPDATE is off so a
// later live run does not download a database by itself.
type GrypeAdapter struct {
	HeadSHA   string
	Exec      ToolExec
	ScanScope kpinventory.ScanScope
	// ConfigPath is the base .grype.yaml, or a file with an empty ignore
	// list when the base has none. Empty means the tool may read the tree.
	ConfigPath string
}

func (a *GrypeAdapter) Name() string { return GrypeToolName }

func (a *GrypeAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	args := buildGrypeArgs(root, a.ConfigPath)
	execFn := toolExecOrDefault(a.Exec, []string{"GRYPE_DB_AUTO_UPDATE=false"})
	stdout, _, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeGrypeFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
	if err != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, err
	}
	version := toolVersion(ctx, binPath, []string{"--version"}, execFn, nil)
	return Result{Coverage: kpreceipt.CoverageCompleted, Findings: findings, Version: version}, nil
}

type grypeDoc struct {
	Matches []grypeMatch `json:"matches"`
}

type grypeMatch struct {
	Vulnerability struct {
		ID       string `json:"id"`
		Severity string `json:"severity"`
	} `json:"vulnerability"`
	Artifact struct {
		Locations []struct {
			Path string `json:"path"`
		} `json:"locations"`
	} `json:"artifact"`
}

func buildGrypeArgs(root, configPath string) []string {
	args := []string{"dir:" + root, "-o", "json"}
	if configPath != "" {
		args = append(args, "-c", configPath)
	}
	return args
}

func decodeGrypeFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, fmt.Errorf("kp-adapter: grype json: empty stdout")
	}
	var doc grypeDoc
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: grype json: %w", err)
	}
	findings := make([]kpreceipt.Finding, 0, len(doc.Matches))
	for _, m := range doc.Matches {
		if m.Vulnerability.ID == "" {
			return nil, fmt.Errorf("kp-adapter: grype json: match without vulnerability id")
		}
		path := "."
		if len(m.Artifact.Locations) > 0 && m.Artifact.Locations[0].Path != "" {
			rel, err := repoRelativePath(root, m.Artifact.Locations[0].Path)
			if err != nil {
				return nil, err
			}
			path = rel
		}
		if path == "." {
			path = "grype-match"
		}
		findings = append(findings, kpreceipt.Finding{
			RuleID:         m.Vulnerability.ID,
			Tool:           GrypeToolName,
			Location:       kpreceipt.Location{Path: path, StartLine: 1, EndLine: 1, SnapshotSHA: snapshotSHA},
			ToolSeverity:   mapGrypeSeverity(m.Vulnerability.Severity),
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return findings, nil
}

func mapGrypeSeverity(level string) string {
	switch strings.ToLower(level) {
	case "critical":
		return "critical"
	case "high":
		return "high"
	case "medium":
		return "medium"
	case "low", "negligible":
		return "low"
	default:
		return "medium"
	}
}
