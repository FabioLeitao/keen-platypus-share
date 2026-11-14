package kpadapter

import (
	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// adapterScanScopeFiltersWorkingTree reports whether findings from adapterID must lie in the
// kp-inventory working-tree scan file set (#295).
//
// Working-tree walkers (filter ON): bandit, ruff, shellcheck, semgrep, zizmor, hadolint, kics,
// trivy (config), gosec, govulncheck, osv-scanner (lockfile/manifest paths are in-tree),
// antq, data-boar — all only emit locations under paths the adapter scanned in the current tree.
//
// History / git-mode (filter OFF): gitleaks — `git .` scans commit history; a leaked secret in a
// later-deleted file is reported at a path no longer in git ls-files. Git mode does not read
// gitignored trees, so #295's ignored-dir goal is unchanged for gitleaks.
func adapterScanScopeFiltersWorkingTree(adapterID string) bool {
	switch adapterID {
	case GitleaksToolName:
		return false
	default:
		return true
	}
}

func filterFindingsToScanScope(adapterID string, scope kpinventory.ScanScope, findings []kpreceipt.Finding) []kpreceipt.Finding {
	if !adapterScanScopeFiltersWorkingTree(adapterID) {
		return findings
	}
	if !scope.EnforcesPathFilter() || len(findings) == 0 {
		return findings
	}
	kept := make([]kpreceipt.Finding, 0, len(findings))
	for _, f := range findings {
		if scope.Contains(f.Location.Path) {
			kept = append(kept, f)
		}
	}
	return kept
}
