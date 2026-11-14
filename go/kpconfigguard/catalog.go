package kpconfigguard

import (
	"path"
	"strings"
)

// CatalogRow describes one scanner-relevant path pattern (#271-A).
type CatalogRow struct {
	Scanner string
	Kind    matchKind
	Pattern string
	Reason  string
}

type matchKind int

const (
	matchExactPath matchKind = 1
	matchBaseName  matchKind = 2
	matchPrefix    matchKind = 3
	matchGlob      matchKind = 4
)

// ToolName is the receipt tool id for config-guard findings.
const ToolName = "kp-config-guard"

// ScannerConfigChangedRule is used for third-party scanner config paths.
const ScannerConfigChangedRule = "kp/scanner-config-changed"

// KPConfigChangedRule is used for paths under .kp/code-security/.
const KPConfigChangedRule = "kp/kp-config-changed"

// SuppressionMarkerAddedRule is used for inline suppression markers on added lines.
const SuppressionMarkerAddedRule = "kp/suppression-marker-added"

// Catalog is the authoritative list of scanner-config and silencing paths.
// Root-anchored (matchExactPath / prefix / glob): gitleaks, semgrep ignore/rules at repo paths,
// bandit, hadolint, zizmor, trivy, kics — tools that only read cwd/root config in KP's model.
var Catalog = []CatalogRow{
	{Scanner: "gitleaks", Kind: matchExactPath, Pattern: ".gitleaks.toml", Reason: "Gitleaks scanner configuration"},
	{Scanner: "gitleaks", Kind: matchExactPath, Pattern: ".gitleaksignore", Reason: "Gitleaks ignore list"},
	{Scanner: "semgrep", Kind: matchExactPath, Pattern: ".semgrepignore", Reason: "Semgrep ignore list"},
	{Scanner: "semgrep", Kind: matchExactPath, Pattern: ".semgrep.yml", Reason: "Semgrep rules configuration"},
	{Scanner: "semgrep", Kind: matchPrefix, Pattern: ".semgrep/", Reason: "Semgrep rules directory"},
	// Hierarchical discovery (walk parents): match any depth by basename.
	{Scanner: "ruff", Kind: matchBaseName, Pattern: "pyproject.toml", Reason: "Python tool tables (ruff/bandit) in pyproject"},
	{Scanner: "ruff", Kind: matchBaseName, Pattern: "ruff.toml", Reason: "Ruff configuration"},
	{Scanner: "ruff", Kind: matchBaseName, Pattern: ".ruff.toml", Reason: "Ruff configuration"},
	{Scanner: "bandit", Kind: matchExactPath, Pattern: ".bandit", Reason: "Bandit configuration"},
	{Scanner: "bandit", Kind: matchExactPath, Pattern: "bandit.yaml", Reason: "Bandit configuration"},
	{Scanner: "shellcheck", Kind: matchBaseName, Pattern: ".shellcheckrc", Reason: "ShellCheck configuration"},
	{Scanner: "hadolint", Kind: matchExactPath, Pattern: ".hadolint.yaml", Reason: "Hadolint configuration"},
	{Scanner: "hadolint", Kind: matchExactPath, Pattern: ".hadolint.yml", Reason: "Hadolint configuration"},
	{Scanner: "zizmor", Kind: matchExactPath, Pattern: "zizmor.yml", Reason: "Zizmor workflow static analysis configuration"},
	{Scanner: "zizmor", Kind: matchExactPath, Pattern: ".github/zizmor.yml", Reason: "Zizmor workflow static analysis configuration"},
	{Scanner: "trivy", Kind: matchExactPath, Pattern: "trivy.yaml", Reason: "Trivy configuration"},
	{Scanner: "trivy", Kind: matchExactPath, Pattern: ".trivyignore", Reason: "Trivy ignore list"},
	{Scanner: "kics", Kind: matchGlob, Pattern: "kics.*", Reason: "KICS configuration file"},
	{Scanner: "kics", Kind: matchGlob, Pattern: ".kics.*", Reason: "KICS configuration file"},
	{Scanner: "osv-scanner", Kind: matchBaseName, Pattern: ".osv-scanner.toml", Reason: "OSV-Scanner configuration"},
	{Scanner: "osv-scanner", Kind: matchBaseName, Pattern: "osv-scanner.toml", Reason: "OSV-Scanner configuration"},
	{Scanner: "data-boar", Kind: matchExactPath, Pattern: ".kp-synthetic-data", Reason: "Declared synthetic-data manifest (privacy silencing channel)"},
	{Scanner: "kp-code-security", Kind: matchPrefix, Pattern: ".kp/code-security/", Reason: "KP baseline, suppressions, and policy files"},
}

// MatchCatalog reports whether repoRelPath is a cataloged scanner-config path.
func MatchCatalog(repoRelPath string) (matched bool, row CatalogRow) {
	p := normalizeRepoPath(repoRelPath)
	if p == "" {
		return false, CatalogRow{}
	}
	for _, entry := range Catalog {
		if catalogRowMatches(entry, p) {
			return true, entry
		}
	}
	return false, CatalogRow{}
}

func catalogRowMatches(entry CatalogRow, repoRelPath string) bool {
	switch entry.Kind {
	case matchExactPath:
		return repoRelPath == entry.Pattern
	case matchBaseName:
		return path.Base(repoRelPath) == entry.Pattern
	case matchPrefix:
		return strings.HasPrefix(repoRelPath, entry.Pattern)
	case matchGlob:
		ok, err := path.Match(entry.Pattern, repoRelPath)
		return err == nil && ok
	default:
		return false
	}
}

func normalizeRepoPath(p string) string {
	p = strings.TrimSpace(p)
	p = strings.ReplaceAll(p, "\\", "/")
	p = strings.TrimPrefix(p, "./")
	return path.Clean(p)
}

func ruleForCatalogPath(repoRelPath string) string {
	if strings.HasPrefix(normalizeRepoPath(repoRelPath), ".kp/code-security/") {
		return KPConfigChangedRule
	}
	return ScannerConfigChangedRule
}
