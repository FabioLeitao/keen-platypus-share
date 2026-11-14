package kpadapter

import (
	"context"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strconv"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// OSVScannerToolName is the adapter id for OSV broad SCA.
const OSVScannerToolName = "osv-scanner"

// OSVOfflineVulnDB configures osv-scanner offline vulnerability comparison (#245).
type OSVOfflineVulnDB struct {
	Name       string
	CacheHome  string
	CapturedAt string
}

// OSVScannerAdapter runs osv-scanner with check-all argv patterns (#232).
type OSVScannerAdapter struct {
	HeadSHA       string
	OfflineVulnDB *OSVOfflineVulnDB
	Exec          ToolExec
	ScanScope     kpinventory.ScanScope
	// ConfigPath is the base osv-scanner.toml, or a file with no ignores
	// when the base has none. Empty means the tool may read the tree.
	ConfigPath string
}

func (a *OSVScannerAdapter) Name() string { return OSVScannerToolName }

func (a *OSVScannerAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	if len(entry.SignalIDs) == 0 {
		return Result{Coverage: kpreceipt.CoverageNotApplicable}, nil
	}
	offline := a.OfflineVulnDB != nil
	args := buildOSVScannerArgs(offline, a.ConfigPath)
	extra := osvOfflineEnv(a.OfflineVulnDB)
	execFn := toolExecOrDefault(a.Exec, extra)
	stdout, stderr, code, runErr := execFn(ctx, binPath, args, root)
	if runErr != nil {
		return Result{Coverage: kpreceipt.CoverageFailed}, runErr
	}
	combined := append(stdout, stderr...)
	if offline && strings.Contains(strings.ToLower(string(combined)), "no offline version of the osv database") {
		return Result{
			Coverage:       kpreceipt.CoverageFailed,
			CoverageReason: "offline vulnerability database unavailable",
		}, nil
	}
	if scannerFailedExit(code) {
		return Result{Coverage: kpreceipt.CoverageFailed}, nil
	}
	findings, err := decodeOSVFindings(stdout, root, adapterHeadSHA(a.HeadSHA))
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

func buildOSVScannerArgs(offline bool, configPath string) []string {
	args := []string{
		"scan", "source",
		"-r", ".",
		"--format", "json",
	}
	if offline {
		args = append(args, "--offline", "--offline-vulnerabilities")
	}
	if configPath != "" {
		args = append(args, "--config", configPath)
	}
	return args
}

func osvOfflineEnv(db *OSVOfflineVulnDB) []string {
	if db == nil || strings.TrimSpace(db.CacheHome) == "" {
		return nil
	}
	return []string{"XDG_CACHE_HOME=" + db.CacheHome}
}

type osvJSON struct {
	Results []osvResult `json:"results"`
}

type osvResult struct {
	Source struct {
		Path string `json:"path"`
	} `json:"source"`
	Packages []osvPackage `json:"packages"`
}

type osvPackage struct {
	Package struct {
		Name    string `json:"name"`
		Version string `json:"version"`
	} `json:"package"`
	Groups []osvGroup `json:"groups"`
}

type osvGroup struct {
	IDs         []string `json:"ids"`
	Aliases     []string `json:"aliases"`
	MaxSeverity string   `json:"max_severity"`
}

func decodeOSVFindings(stdout []byte, root, snapshotSHA string) ([]kpreceipt.Finding, error) {
	stdout = trimJSONStdout(stdout)
	if len(stdout) == 0 {
		return nil, nil
	}
	var doc osvJSON
	if err := json.Unmarshal(stdout, &doc); err != nil {
		return nil, fmt.Errorf("kp-adapter: osv-scanner json: %w", err)
	}
	var findings []kpreceipt.Finding
	for _, res := range doc.Results {
		relPath, err := repoRelativePath(root, res.Source.Path)
		if err != nil {
			return nil, err
		}
		for _, pkg := range res.Packages {
			for _, grp := range pkg.Groups {
				ruleID := osvRuleID(grp, pkg.Package.Name)
				if ruleID == "" {
					continue
				}
				findings = append(findings, kpreceipt.Finding{
					RuleID: ruleID,
					Tool:   OSVScannerToolName,
					Location: kpreceipt.Location{
						Path:        relPath,
						StartLine:   1,
						EndLine:     1,
						SnapshotSHA: snapshotSHA,
					},
					ToolSeverity:   mapOSVSeverity(grp.MaxSeverity),
					CandidateState: kpreceipt.CandidateSuspected,
				})
			}
		}
	}
	return findings, nil
}

func osvRuleID(grp osvGroup, pkgName string) string {
	for _, a := range grp.Aliases {
		if strings.HasPrefix(a, "CVE-") {
			return fmt.Sprintf("%s@%s", a, pkgName)
		}
	}
	if len(grp.IDs) > 0 {
		return fmt.Sprintf("%s@%s", grp.IDs[0], pkgName)
	}
	return ""
}

func mapOSVSeverity(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "medium"
	}
	f, err := strconv.ParseFloat(raw, 64)
	if err != nil {
		return "medium"
	}
	switch {
	case f >= 7.0:
		return "high"
	case f >= 4.0:
		return "medium"
	default:
		return "low"
	}
}

func repoRelativePath(root, path string) (string, error) {
	path = filepath.Clean(path)
	root = filepath.Clean(root)
	if path == "." {
		return ".", nil
	}
	if !filepath.IsAbs(path) {
		p := filepath.ToSlash(path)
		return strings.TrimPrefix(p, "./"), nil
	}
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return "", fmt.Errorf("kp-adapter: osv path %q: %w", path, err)
	}
	if strings.HasPrefix(rel, "..") {
		return "", fmt.Errorf("kp-adapter: osv path outside root")
	}
	return filepath.ToSlash(rel), nil
}

func trimJSONStdout(b []byte) []byte {
	s := strings.TrimSpace(string(b))
	if len(s) == 0 {
		return b
	}
	if i := strings.IndexAny(s, "[{"); i > 0 {
		s = s[i:]
	}
	return []byte(s)
}
