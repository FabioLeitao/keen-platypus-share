package kpconfigguard

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestDetectConfigFileChanges_golden(t *testing.T) {
	in := loadDiffFixture(t, "diff_config_changed.json")
	findings := detectConfigFileChanges(in)
	var config []Finding
	for _, f := range findings {
		if f.RuleID == ScannerConfigChangedRule || f.RuleID == KPConfigChangedRule {
			config = append(config, f)
		}
	}
	if len(config) != 3 {
		t.Fatalf("findings %d want 3: %+v", len(config), config)
	}
	paths := map[string]string{
		".gitleaks.toml":                      ScannerConfigChangedRule,
		".kp/code-security/suppressions.json": KPConfigChangedRule,
		".semgrep/rules/custom.yml":           ScannerConfigChangedRule,
	}
	for _, f := range config {
		wantRule := paths[f.Location.Path]
		if f.RuleID != wantRule {
			t.Fatalf("path %q rule %q want %q", f.Location.Path, f.RuleID, wantRule)
		}
		if f.Tool != ToolName || f.CandidateState != "suspected" {
			t.Fatalf("finding %+v", f)
		}
		if f.ToolSeverity != "warning" {
			t.Fatalf("severity %q", f.ToolSeverity)
		}
	}
}

func loadDiffFixture(t *testing.T, name string) DiffInput {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	var in DiffInput
	if err := json.Unmarshal(b, &in); err != nil {
		t.Fatal(err)
	}
	return in
}
