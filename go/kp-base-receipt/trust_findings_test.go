package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestTrustFindingsFromDiffJSON_kpConfigChanged(t *testing.T) {
	dir := t.TempDir()
	diff := filepath.Join(dir, "prep.json")
	raw := `{
  "ok": true,
  "base_sha": "` + strings.Repeat("a", 40) + `",
  "head_sha": "` + strings.Repeat("b", 40) + `",
  "changed_files": [{"status":"modified","filename":".kp/code-security/suppressions.json"}],
  "added_lines": []
}`
	if err := os.WriteFile(diff, []byte(raw), 0o644); err != nil {
		t.Fatal(err)
	}
	findings, _, _, err := trustFindingsFromDiffJSON(diff)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 || findings[0].RuleID != "kp/kp-config-changed" {
		t.Fatalf("%+v", findings)
	}
}

func TestCLI_WriteReceiptWithTrustFindings(t *testing.T) {
	root := t.TempDir()
	review := t.TempDir()
	if err := os.WriteFile(filepath.Join(review, "AGENTS.md"), []byte("a\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	tpl := filepath.Join(root, "templates", "kp-review-phased")
	if err := os.MkdirAll(tpl, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tpl, "base.json"), []byte("{}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	diff := filepath.Join(t.TempDir(), "prep.json")
	raw := `{
  "ok": true,
  "base_sha": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "head_sha": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
  "changed_files": [{"status":"modified","filename":".kp/code-security/policy.json"}],
  "added_lines": []
}`
	if err := os.WriteFile(diff, []byte(raw), 0o644); err != nil {
		t.Fatal(err)
	}
	out := filepath.Join(t.TempDir(), "receipt.json")
	rc := run([]string{
		"write",
		"--out", out,
		"--repo", "DataBoar/example",
		"--base-sha", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		"--head-sha", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		"--started", "2026-09-26T12:00:00Z",
		"--finished", "2026-09-26T12:00:05Z",
		"--instructions-root", review,
		"--repo-dir", root,
		"--diff-json", diff,
		"--tool", "kp-diff-prep|completed|/opt/kp-diff-prep|dev",
		"--tool", "kp-code-review|not_applicable||",
	})
	if rc != 0 {
		t.Fatalf("exit %d", rc)
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	var receipt kpreceipt.RunReceipt
	if err := json.Unmarshal(data, &receipt); err != nil {
		t.Fatal(err)
	}
	if err := kpreceipt.ValidateRunReceipt(&receipt); err != nil {
		t.Fatal(err)
	}
	if len(receipt.Findings) != 1 {
		t.Fatalf("findings %d", len(receipt.Findings))
	}
	var guard *kpreceipt.ToolRecord
	for i := range receipt.Tools {
		if receipt.Tools[i].Name == "kp-config-guard" {
			guard = &receipt.Tools[i]
		}
	}
	if guard == nil || !strings.Contains(guard.Version, "lines-") {
		t.Fatal("config guard did not record line count")
	}
}
