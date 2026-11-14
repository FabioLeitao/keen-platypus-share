package kpreceipt

import (
	"strings"
	"testing"
)

func TestSchemaVersionForContent_runIDStays15WithoutNotConfigured(t *testing.T) {
	receipt := minimalReceipt15()
	if got := SchemaVersionForContent(receipt); got != "1.5" {
		t.Fatalf("schema %q want 1.5", got)
	}
}

func TestSchemaVersionForContent_notConfiguredEmits16AndValidates(t *testing.T) {
	receipt := minimalReceipt15()
	receipt.Tools[0].Coverage = CoverageNotConfigured
	receipt.Tools[0].Version = ""
	receipt.Tools[0].CoverageReason = "pass --offline-bundle"
	got := SchemaVersionForContent(receipt)
	if got != "1.6" {
		t.Fatalf("schema %q want 1.6", got)
	}
	receipt.SchemaVersion = got
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
}

func TestSchemaVersionForContent_commitEmits17(t *testing.T) {
	receipt := minimalReceipt15()
	receipt.SchemaVersion = "1.6"
	receipt.Tools[0].Name = "gitleaks"
	exists := false
	receipt.Findings = []Finding{{
		RuleID:         "generic-api-key@abc",
		Tool:           "gitleaks",
		ToolSeverity:   "high",
		CandidateState: CandidateSuspected,
		Commit:         strings.Repeat("a", 40),
		ExistsAtHead:   &exists,
		Location: Location{
			Path:        "config/leak.env",
			StartLine:   10,
			EndLine:     10,
			SnapshotSHA: strings.Repeat("c", 40),
		},
	}}
	if got := SchemaVersionForContent(receipt); got != "1.7" {
		t.Fatalf("schema %q want 1.7", got)
	}
	receipt.SchemaVersion = "1.7"
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
	receipt.SchemaVersion = "1.6"
	err := ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "commit requires schema_version >= 1.7") {
		t.Fatalf("expected 1.7 gate, got %v", err)
	}
}

func TestSchemaVersionForContent_truncationEmits18(t *testing.T) {
	receipt := minimalReceipt15()
	receipt.InventoryTruncated = true
	receipt.InventoryTruncation = &InventoryTruncation{
		Reasons:      []string{"file_bytes"},
		MaxFileBytes: 65536,
		MaxFiles:     50000,
	}
	if got := SchemaVersionForContent(receipt); got != "1.8" {
		t.Fatalf("schema %q want 1.8", got)
	}
	receipt.SchemaVersion = "1.8"
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
	if got := receipt.InventoryTruncation.Summary(); got != "file_bytes, max_file_bytes=65536, max_files=50000" {
		t.Fatalf("summary %q", got)
	}
	receipt.SchemaVersion = "1.7"
	err := ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "inventory_truncation requires schema_version >= 1.8") {
		t.Fatalf("expected 1.8 gate, got %v", err)
	}
	receipt.SchemaVersion = "1.7"
	receipt.InventoryTruncation = nil
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("1.7 with only inventory_truncated must stay valid: %v", err)
	}
}

func TestSchemaVersionForContent_candidateReasonEmits19(t *testing.T) {
	receipt := minimalReceipt15()
	receipt.Findings = []Finding{{
		RuleID:          "generic-api-key@abc",
		Tool:            "semgrep",
		ToolSeverity:    "high",
		CandidateState:  CandidateDismissed,
		CandidateReason: "generic-api-key: prose without a key assignment",
		Location: Location{
			Path:        "docs/note.md",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: strings.Repeat("c", 40),
		},
	}}
	if got := SchemaVersionForContent(receipt); got != "1.9" {
		t.Fatalf("schema %q want 1.9", got)
	}
	receipt.SchemaVersion = "1.9"
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
	receipt.SchemaVersion = "1.8"
	err := ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "candidate_reason requires schema_version >= 1.9") {
		t.Fatalf("expected 1.9 gate, got %v", err)
	}
	receipt.SchemaVersion = "1.8"
	receipt.Findings[0].CandidateReason = ""
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatalf("dismissed without candidate_reason must stay valid: %v", err)
	}
}

func TestValidateRunReceipt_v16WithoutHistoryFields(t *testing.T) {
	receipt := minimalReceipt15()
	receipt.SchemaVersion = "1.6"
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
}

func TestValidateRunReceipt_notConfiguredRejectedAt15(t *testing.T) {
	raw := readFile(t, testdataPath(t, "invalid/not_configured_requires_1_6.json"))
	_, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err == nil || !strings.Contains(err.Error(), "not_configured requires schema_version >= 1.6") {
		t.Fatalf("expected not_configured gate, got %v", err)
	}
}

func minimalReceipt15() *RunReceipt {
	return &RunReceipt{
		SchemaVersion: "1.5",
		RunID:         "0123456789abcdef0123456789abcdef",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       strings.Repeat("b", 40),
		HeadSHA:       strings.Repeat("c", 40),
		Scope:         "full",
		Tools: []ToolRecord{{
			Name:     "semgrep",
			Version:  "1.0.0",
			Coverage: CoverageCompleted,
		}},
		Egress:             EgressRecord{State: EgressLocalOnly},
		InstructionsDigest: strings.Repeat("d", 64),
		Timings: Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
}
