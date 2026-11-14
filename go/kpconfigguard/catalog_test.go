package kpconfigguard

import "testing"

func TestCatalog_matchesKnownScannerConfigPaths(t *testing.T) {
	cases := []string{
		".gitleaks.toml",
		".gitleaksignore",
		".semgrepignore",
		".semgrep.yml",
		".semgrep/rules/custom.yaml",
		"pyproject.toml",
		"ruff.toml",
		".ruff.toml",
		".bandit",
		"bandit.yaml",
		".shellcheckrc",
		".hadolint.yaml",
		"zizmor.yml",
		".github/zizmor.yml",
		"trivy.yaml",
		".trivyignore",
		"kics.config",
		".osv-scanner.toml",
		"osv-scanner.toml",
		".kp-synthetic-data",
		".kp/code-security/baseline.json",
		".kp/code-security/policy.json",
	}
	for _, p := range cases {
		ok, row := MatchCatalog(p)
		if !ok {
			t.Fatalf("expected match for %q", p)
		}
		if row.Reason == "" || row.Scanner == "" {
			t.Fatalf("row %q incomplete: %+v", p, row)
		}
	}
}

func TestCatalog_matchesNestedHierarchicalConfigNames(t *testing.T) {
	nested := []struct {
		path    string
		scanner string
	}{
		{"pkg/ruff.toml", "ruff"},
		{"scripts/.ruff.toml", "ruff"},
		{"services/api/pyproject.toml", "ruff"},
		{"scripts/.shellcheckrc", "shellcheck"},
		{"pkg/osv-scanner.toml", "osv-scanner"},
		{".kp/cache/.osv-scanner.toml", "osv-scanner"},
	}
	for _, tc := range nested {
		ok, row := MatchCatalog(tc.path)
		if !ok {
			t.Fatalf("expected nested match for %q", tc.path)
		}
		if row.Scanner != tc.scanner {
			t.Fatalf("%q scanner want %q got %q", tc.path, tc.scanner, row.Scanner)
		}
	}
}

func TestCatalog_doesNotOverMatch(t *testing.T) {
	for _, p := range []string{
		"docs/pyproject.toml.md",
		"vendor/.gitleaks.toml.bak",
		"not-semgrep.yml",
		"my.semgrep.yml",
		"kp/code-security/policy.json",
	} {
		if ok, _ := MatchCatalog(p); ok {
			t.Fatalf("should not match %q", p)
		}
	}
}

func TestCatalog_kpConfigUsesKPRule(t *testing.T) {
	if ruleForCatalogPath(".kp/code-security/suppressions.json") != KPConfigChangedRule {
		t.Fatal("kp path rule")
	}
	if ruleForCatalogPath(".gitleaks.toml") != ScannerConfigChangedRule {
		t.Fatal("scanner rule")
	}
}
