package kpreport

import (
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRecommendation_absentWithoutCandidateValidation(t *testing.T) {
	receipt := recommendationReceipt(nil)
	receipt.CandidatesSummary = nil
	md := RenderMarkdown(receipt, Options{})
	if strings.Contains(md, "## Recommendation") {
		t.Fatalf("recommendation without validation:\n%s", md)
	}
}

func TestRecommendation_groupsDismissedAndKeepsThemOffTheActiveTable(t *testing.T) {
	dismissed := finding("gitleaks", "curl-auth-header@abc", "docs/ops.md", "high")
	dismissed.CandidateState = kpreceipt.CandidateDismissed
	dismissed.CandidateReason = "curl-auth-header: no credential header on the finding line"
	receipt := recommendationReceipt([]kpreceipt.Finding{dismissed, dismissed})
	md := RenderMarkdown(receipt, Options{})
	if !strings.Contains(md, "No active findings") {
		t.Fatal("dismissed findings must stay out of the active table")
	}
	if !strings.Contains(md, "curl-auth-header: no credential header on the finding line") {
		t.Fatalf("dismiss reason missing:\n%s", md)
	}
	if !strings.Contains(md, "| `gitleaks` | `curl-auth-header@abc` | `docs` | `curl-auth-header: no credential header on the finding line` | 2 |") {
		t.Fatalf("dismissed group:\n%s", md)
	}
	if !strings.Contains(md, "| docs | 0 | 0 | 0 | 2 | 0 |") {
		t.Fatalf("class counts:\n%s", md)
	}
}

func TestRecommendation_groupsDefaultInconclusiveAndCapsProductionList(t *testing.T) {
	var findings []kpreceipt.Finding
	for i := 0; i < 22; i++ {
		f := finding("bandit", "B101", "api/handler.py", "low")
		if i == 0 {
			f.ToolSeverity = "critical"
			f.Location.Path = "api/first.py"
		}
		f.CandidateState = kpreceipt.CandidateInconclusive
		f.CandidateReason = reasonNoDecisiveOutcome
		f.Location.StartLine = i + 1
		findings = append(findings, f)
	}
	grouped := finding("bandit", "B101", "tests/test_app.py", "low")
	grouped.CandidateState = kpreceipt.CandidateInconclusive
	grouped.CandidateReason = reasonSafeReproDisabled
	findings = append(findings, grouped, grouped)
	receipt := recommendationReceipt(findings)
	md := RenderMarkdown(receipt, Options{})
	if !strings.Contains(md, "api/first.py:1") {
		t.Fatal("highest severity production finding must lead the list")
	}
	look := md[strings.Index(md, "### Look here first"):strings.Index(md, "### Inconclusive")]
	if strings.Count(look, "api/handler.py:") != recommendationLookFirstLimit-1 {
		t.Fatalf("production list lines:\n%s", look)
	}
	if !strings.Contains(md, "2 more production inconclusive findings are in the counts below.") {
		t.Fatalf("overflow note:\n%s", md)
	}
	if !strings.Contains(md, "| `bandit` | `B101` | `production` | `"+reasonNoDecisiveOutcome+"` | 22 |") {
		t.Fatalf("production group:\n%s", md)
	}
	if !strings.Contains(md, "| `bandit` | `B101` | `tests` | `"+reasonSafeReproDisabled+"` | 2 |") {
		t.Fatalf("test group:\n%s", md)
	}
	if strings.Count(md, reasonSafeReproDisabled) != 1 {
		t.Fatalf("default test reason must be one grouped row, not one line per finding:\n%s", md)
	}
}

func recommendationReceipt(findings []kpreceipt.Finding) *kpreceipt.RunReceipt {
	summary := kpreceipt.SummarizeCandidates(findings)
	return &kpreceipt.RunReceipt{
		SchemaVersion: "1.9",
		RunID:         "0123456789abcdef0123456789abcdef",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       strings.Repeat("a", 40),
		HeadSHA:       strings.Repeat("b", 40),
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:     "bandit",
			Version:  "1.0.0",
			Coverage: kpreceipt.CoverageCompleted,
		}, {
			Name:     "gitleaks",
			Version:  "8.0.0",
			Coverage: kpreceipt.CoverageCompleted,
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: strings.Repeat("c", 64),
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings:          findings,
		CandidatesSummary: &summary,
	}
}
