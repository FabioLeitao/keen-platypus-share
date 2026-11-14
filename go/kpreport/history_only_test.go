package kpreport

import (
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRenderMarkdown_historyOnlyIsNotSafe(t *testing.T) {
	exists := false
	commit := strings.Repeat("a", 40)
	receipt := &kpreceipt.RunReceipt{
		Repo:    "org/repo",
		Mission: "code-security",
		Scope:   "full",
		HeadSHA: strings.Repeat("b", 40),
		Tools: []kpreceipt.ToolRecord{{
			Name:     "gitleaks",
			Version:  "8.0.0",
			Coverage: kpreceipt.CoverageCompleted,
		}},
		Findings: []kpreceipt.Finding{{
			RuleID:         "generic-api-key@abc",
			Tool:           "gitleaks",
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Commit:         commit,
			ExistsAtHead:   &exists,
			Location: kpreceipt.Location{
				Path:      "docs/old.md",
				StartLine: 5,
				EndLine:   5,
			},
		}},
	}
	md := RenderMarkdown(receipt, Options{})
	if !strings.Contains(md, commit) || !strings.Contains(md, commit[:12]) || !strings.Contains(md, "history only") {
		t.Fatalf("location missing commit or history only:\n%s", md)
	}
	if !strings.Contains(md, "must be rotated") || !strings.Contains(md, "does not mean the secret is safe") {
		t.Fatalf("rotation sentence missing:\n%s", md)
	}
	blob, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	text := string(blob)
	if !strings.Contains(text, `"kp_commit": "`+commit+`"`) || !strings.Contains(text, `"kp_exists_at_head": "false"`) {
		t.Fatalf("sarif properties missing:\n%s", text)
	}
}
