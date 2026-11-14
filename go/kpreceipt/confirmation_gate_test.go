package kpreceipt

import (
	"strings"
	"testing"
)

func TestValidateRunReceipt_confirmedRejectedBelowSchema13(t *testing.T) {
	raw := readFile(t, testdataPath(t, "invalid/confirmed_requires_1_3.json"))
	_, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err == nil || !strings.Contains(err.Error(), "confirmed requires schema_version >= 1.3") {
		t.Fatalf("expected confirmed gate below 1.3, got %v", err)
	}
}

func TestValidateRunReceipt_confirmedRequiresDeterministicOrHuman(t *testing.T) {
	receipt := minimalReceipt13()
	receipt.Findings[0].CandidateState = CandidateConfirmed
	receipt.Findings[0].Confirmations = []Confirmation{{
		Source:   ConfirmationLLM,
		Tool:     "harness",
		Evidence: "model said yes",
	}}
	err := ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), "deterministic or human") {
		t.Fatalf("expected confirmation gate error, got %v", err)
	}
}

func TestValidateRunReceipt_confirmedWithDeterministicOK(t *testing.T) {
	receipt := minimalReceipt13()
	receipt.Findings[0].CandidateState = CandidateConfirmed
	receipt.Findings[0].Confirmations = []Confirmation{{
		Source:   ConfirmationDeterministic,
		Tool:     "rule-check",
		Evidence: "matched fixture",
	}}
	if err := ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
}

func TestValidateRunReceipt_confirmationsRequireSchema13(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Findings[0].Confirmations = []Confirmation{{
		Source:   ConfirmationHuman,
		Tool:     "operator",
		Evidence: "reviewed",
	}}
	err = ValidateRunReceipt(receipt)
	if err == nil || !strings.Contains(err.Error(), ">= 1.3") {
		t.Fatalf("expected 1.3 gate, got %v", err)
	}
}

func minimalReceipt13() *RunReceipt {
	return &RunReceipt{
		SchemaVersion:      "1.3",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            stringsRepeat64("a"),
		HeadSHA:            stringsRepeat64("b"),
		Scope:              "diff",
		InstructionsDigest: stringsRepeat64("c"),
		Tools: []ToolRecord{{
			Name:     "semgrep",
			Version:  "1.0.0",
			Coverage: CoverageCompleted,
		}},
		Egress: EgressRecord{State: EgressLocalOnly},
		Timings: Timings{
			StartedAt:  "2026-09-26T00:00:00Z",
			FinishedAt: "2026-09-26T00:00:01Z",
		},
		Findings: []Finding{{
			RuleID:         "rule",
			Tool:           "semgrep",
			ToolSeverity:   "HIGH",
			CandidateState: CandidateSuspected,
			Location: Location{
				Path:        "src/main.go",
				StartLine:   1,
				EndLine:     1,
				SnapshotSHA: stringsRepeat64("b"),
			},
		}},
	}
}
