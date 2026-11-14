package kpreport

import (
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestClassifyPath(t *testing.T) {
	cases := []struct {
		path string
		want PathClass
	}{
		{"api/handler.py", PathClassProduction},
		{"contest/a.py", PathClassProduction},
		{"scripts/run.sh", PathClassScripts},
		{"bin/kp-code-security", PathClassScripts},
		{"pkg/scripts/run.sh", PathClassScripts},
		{"docs/ops/curl.md", PathClassDocs},
		{"README.md", PathClassDocs},
		{"scripts/README.md", PathClassDocs},
		{"tests/test_app.py", PathClassTests},
		{"pkg/foo_test.go", PathClassTests},
		{"test_helper.py", PathClassTests},
		{"pkg/test/helper.py", PathClassTests},
		{"tests/data/hybrid_hostile.jwt", PathClassFixtures},
		{"pkg/testdata/sample.json", PathClassFixtures},
		{"fixtures/token.txt", PathClassFixtures},
	}
	for _, tc := range cases {
		if got := ClassifyPath(tc.path); got != tc.want {
			t.Fatalf("%s class %q want %q", tc.path, got, tc.want)
		}
	}
}

func TestRenderMarkdown_sortsByPathClassThenSeverity(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.5",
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
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: strings.Repeat("c", 64),
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings: []kpreceipt.Finding{
			finding("bandit", "B101", "fixtures/a.py", "high"),
			finding("bandit", "B104", "api/low.py", "low"),
			finding("bandit", "B108", "api/crit.py", "critical"),
			finding("bandit", "B701", "tests/test_app.py", "medium"),
		},
	}
	md := RenderMarkdown(receipt, Options{})
	rows := tableDataRows(md, "## Findings")
	if len(rows) != 4 {
		t.Fatalf("rows %d\n%s", len(rows), md)
	}
	want := []string{
		"api/crit.py:1",
		"api/low.py:1",
		"tests/test_app.py:1",
		"fixtures/a.py:1",
	}
	for i, row := range rows {
		if !strings.Contains(row, want[i]) {
			t.Fatalf("row %d %q want location %s\n%s", i, row, want[i], md)
		}
	}
	if !strings.Contains(rows[0], "production") || !strings.Contains(rows[0], "critical") {
		t.Fatalf("first row %q", rows[0])
	}
	if !strings.Contains(rows[2], "tests") || !strings.Contains(rows[3], "fixtures") {
		t.Fatalf("class rows\n%s", md)
	}
}

func finding(tool, rule, path, severity string) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         rule,
		Tool:           tool,
		ToolSeverity:   severity,
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        path,
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: strings.Repeat("b", 40),
		},
	}
}
