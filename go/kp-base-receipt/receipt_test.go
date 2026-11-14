package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const testInstrDigest = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

func TestBuildBaseReceipt_GoldenValidatesClean(t *testing.T) {
	receipt := buildBaseReceipt(baseReceiptInput{
		Repo:               "DataBoar/example",
		BaseSHA:            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		HeadSHA:            "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		Scope:              "diff",
		InstructionsDigest: testInstrDigest,
		StartedAt:          "2026-09-26T12:00:00Z",
		FinishedAt:         "2026-09-26T12:00:05Z",
		Egress:             kpreceipt.EgressLocalOnly,
		Tools: []baseToolOutcome{
			{Name: "kp-diff-prep", Coverage: kpreceipt.CoverageCompleted, Path: "/opt/kp/kp-diff-prep", Version: "dev"},
			{Name: "kp-code-review", Coverage: kpreceipt.CoverageCompleted, Path: "/opt/kp/kp-code-review", Version: "fpc"},
			{Name: "kp-review-clj-tier0", Coverage: kpreceipt.CoverageNotApplicable},
		},
	})
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("ValidateRunReceipt: %v", err)
	}
	if receipt.Verdict() != kpreceipt.VerdictClean {
		t.Fatalf("verdict: got %q want clean", receipt.Verdict())
	}
	if receipt.Mission != missionCodeSecurity {
		t.Fatalf("mission: %q", receipt.Mission)
	}
	if receipt.SchemaVersion != "1.2" {
		t.Fatalf("schema_version: %q", receipt.SchemaVersion)
	}
}

func TestBuildBaseReceipt_FailedToolIncomplete(t *testing.T) {
	receipt := buildBaseReceipt(baseReceiptInput{
		Repo:               "DataBoar/example",
		BaseSHA:            "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		HeadSHA:            "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		Scope:              "diff",
		InstructionsDigest: testInstrDigest,
		StartedAt:          "2026-09-26T12:00:00Z",
		FinishedAt:         "2026-09-26T12:00:02Z",
		Egress:             kpreceipt.EgressLocalOnly,
		Tools: []baseToolOutcome{
			{Name: "kp-diff-prep", Coverage: kpreceipt.CoverageCompleted, Path: "/opt/kp/kp-diff-prep", Version: "dev"},
			{Name: "kp-code-review", Coverage: kpreceipt.CoverageFailed, Path: "/opt/kp/kp-code-review", Version: "fpc"},
		},
	})
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("ValidateRunReceipt: %v", err)
	}
	if receipt.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict: got %q want incomplete", receipt.Verdict())
	}
}

func TestWriteBaseReceiptFile_RoundTripValidate(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "receipt.json")
	receipt := buildBaseReceipt(baseReceiptInput{
		Repo:               "local:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		BaseSHA:            "cccccccccccccccccccccccccccccccccccccccc",
		HeadSHA:            "dddddddddddddddddddddddddddddddddddddddd",
		Scope:              "diff",
		InstructionsDigest: testInstrDigest,
		StartedAt:          "2026-09-26T15:00:00Z",
		FinishedAt:         "2026-09-26T15:00:01Z",
		Egress:             kpreceipt.EgressLocalOnly,
		Tools: []baseToolOutcome{
			{Name: "kp-diff-prep", Coverage: kpreceipt.CoverageCompleted, Path: "/tmp/kp-diff-prep", Version: "dev"},
		},
	})
	if err := writeBaseReceiptFile(path, receipt); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var decoded kpreceipt.RunReceipt
	if err := json.Unmarshal(data, &decoded); err != nil {
		t.Fatal(err)
	}
	if err := kpreceipt.ValidateRunReceipt(&decoded); err != nil {
		t.Fatalf("decoded: %v", err)
	}
}

func TestPhasedBaseInstructionsDigest(t *testing.T) {
	root := t.TempDir()
	repo := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "AGENTS.md"), []byte("agents\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	tplDir := filepath.Join(repo, "templates", "kp-review-phased")
	if err := os.MkdirAll(tplDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tplDir, "base.json"), []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	d1, err := phasedBaseInstructionsDigest(root, repo, "diff", "local_only")
	if err != nil {
		t.Fatal(err)
	}
	if len(d1) != 64 {
		t.Fatalf("digest len %d", len(d1))
	}
	d2, err := phasedBaseInstructionsDigest(root, repo, "diff", "local_only")
	if err != nil || d1 != d2 {
		t.Fatalf("stable digest")
	}
}
