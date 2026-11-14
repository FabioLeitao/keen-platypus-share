package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestCLI_WriteGoldenReceipt(t *testing.T) {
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
		"--tool", "kp-diff-prep|completed|/opt/kp-diff-prep|dev",
		"--tool", "kp-code-review|completed|/opt/kp-code-review|fpc",
		"--tool", "kp-review-clj-tier0|not_applicable||",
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
	if receipt.Verdict() != kpreceipt.VerdictClean {
		t.Fatalf("verdict %q", receipt.Verdict())
	}
}

func TestCLI_FailedToolIncomplete(t *testing.T) {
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
	out := filepath.Join(t.TempDir(), "receipt.json")
	rc := run([]string{
		"write",
		"--out", out,
		"--repo", "DataBoar/example",
		"--base-sha", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		"--head-sha", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		"--started", "2026-09-26T12:00:00Z",
		"--finished", "2026-09-26T12:00:02Z",
		"--instructions-root", review,
		"--repo-dir", root,
		"--tool", "kp-diff-prep|completed|/opt/kp-diff-prep|dev",
		"--tool", "kp-code-review|failed|/opt/kp-code-review|fpc",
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
	if receipt.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", receipt.Verdict())
	}
}
