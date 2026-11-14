package kpreceipt

import (
	"strings"
	"testing"
)

func TestValidateRunReceipt_invalidFindingPath_namesToolRuleAndPath(t *testing.T) {
	receipt := minimalValidReceipt()
	receipt.Findings = []Finding{{
		RuleID:         "RULE.EXAMPLE",
		Tool:           "shellcheck",
		ToolSeverity:   "high",
		CandidateState: CandidateSuspected,
		Location: Location{
			Path:        "/absolute/outside/style.go",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: receipt.HeadSHA,
		},
	}}
	err := ValidateRunReceipt(receipt)
	if err == nil {
		t.Fatal("expected validation error")
	}
	msg := err.Error()
	if !strings.Contains(msg, `tool "shellcheck"`) {
		t.Fatalf("expected tool in error, got %q", msg)
	}
	if !strings.Contains(msg, `rule_id "RULE.EXAMPLE"`) {
		t.Fatalf("expected rule_id in error, got %q", msg)
	}
	if !strings.Contains(msg, `path "/absolute/outside/style.go"`) {
		t.Fatalf("expected path in error, got %q", msg)
	}
	if !strings.Contains(msg, "repo-relative") {
		t.Fatalf("expected path rule in error, got %q", msg)
	}
}
