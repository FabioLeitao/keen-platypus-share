package kpreport

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestSARIF_incompleteRun_propertiesNotificationsAndSyntheticResult(t *testing.T) {
	receipt := loadReceipt(t, "receipt_incomplete_failed_tool.json")
	raw, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	run := firstSARIFRun(t, raw)
	props, _ := run["properties"].(map[string]interface{})
	if props["kp_verdict"] != "incomplete" {
		t.Fatalf("kp_verdict %v", props["kp_verdict"])
	}
	if props["kp_complete"] != false {
		t.Fatalf("kp_complete %v", props["kp_complete"])
	}
	inv := run["invocations"].([]interface{})
	var failedNotif bool
	for _, item := range inv {
		m := item.(map[string]interface{})
		p, _ := m["properties"].(map[string]interface{})
		if p["kp_coverage"] == "failed" {
			notifs, _ := m["toolExecutionNotifications"].([]interface{})
			if len(notifs) == 0 {
				t.Fatal("failed tool needs toolExecutionNotifications")
			}
			n0 := notifs[0].(map[string]interface{})
			if n0["level"] != "error" {
				t.Fatalf("notification level %v", n0["level"])
			}
			failedNotif = true
		}
	}
	if !failedNotif {
		t.Fatal("expected failed tool notification")
	}
	results := run["results"].([]interface{})
	if len(results) == 0 {
		t.Fatal("incomplete run must include synthetic coverage result")
	}
	var sawSynthetic bool
	for _, r := range results {
		rm := r.(map[string]interface{})
		if rm["ruleId"] == sarifRuleCoverageIncomplete {
			sawSynthetic = true
			if rm["level"] != "error" {
				t.Fatalf("synthetic level %v", rm["level"])
			}
		}
	}
	if !sawSynthetic {
		t.Fatal("missing kp/coverage-incomplete result")
	}
}

func TestSeverityToSARIFLevel_unknownFailsClosed(t *testing.T) {
	if severityToSARIFLevel("weird") != "error" {
		t.Fatal("unknown severity must map to error")
	}
	if severityToSARIFLevel("high") != "error" {
		t.Fatal("high")
	}
	if severityToSARIFLevel("low") != "note" {
		t.Fatal("low")
	}
}

func TestSARIF_artifactURI_percentEncodesSegments(t *testing.T) {
	cases := map[string]string{
		"a b/c":    "a%20b/c",
		"a#b":      "a%23b",
		"a?b":      "a%3Fb",
		"%2e%2e/x": "%252e%252e/x",
		"https:x":  "https%3Ax",
	}
	for in, want := range cases {
		if got := sarifArtifactURI(in); got != want {
			t.Fatalf("%q: got %q want %q", in, got, want)
		}
	}
}

func TestSARIF_dismissedAndSyntheticUseSuppressions(t *testing.T) {
	head := strings.Repeat("b", 40)
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.2",
		Repo:          "org/r",
		Mission:       "code-security",
		BaseSHA:       head,
		HeadSHA:       head,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name: "semgrep", Coverage: kpreceipt.CoverageCompleted, Version: "1",
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: strings.Repeat("c", 64),
		Timings: kpreceipt.Timings{
			StartedAt: "2026-09-26T12:00:00Z", FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings: []kpreceipt.Finding{
			{
				RuleID: "R1", Tool: "semgrep", ToolSeverity: "high",
				CandidateState: kpreceipt.CandidateDismissed,
				Location:       kpreceipt.Location{Path: "x.go", StartLine: 1, EndLine: 1, SnapshotSHA: head},
			},
			{
				RuleID: "boar/T.synthetic", Tool: "data-boar", ToolSeverity: "low",
				CandidateState: kpreceipt.CandidateSuspected,
				Location:       kpreceipt.Location{Path: "y.go", StartLine: 2, EndLine: 2, SnapshotSHA: head},
			},
		},
	}
	raw, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	run := firstSARIFRun(t, raw)
	results := run["results"].([]interface{})
	if len(results) != 2 {
		t.Fatalf("results %d want 2 suppressed findings", len(results))
	}
	for _, r := range results {
		rm := r.(map[string]interface{})
		sup, _ := rm["suppressions"].([]interface{})
		if len(sup) == 0 {
			t.Fatalf("missing suppressions on %v", rm["ruleId"])
		}
	}
}

func firstSARIFRun(t *testing.T, raw []byte) map[string]interface{} {
	t.Helper()
	var doc map[string]interface{}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	runs := doc["runs"].([]interface{})
	return runs[0].(map[string]interface{})
}
