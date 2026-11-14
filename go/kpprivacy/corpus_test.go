package kpprivacy

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestCorpus_plausibleFixtureYieldsAtLeastOneFinding(t *testing.T) {
	csvPath := filepath.Join("testdata", "kp235_probe.csv")
	if _, err := os.Stat(csvPath); err != nil {
		t.Fatalf("corpus csv: %v", err)
	}
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	repoRoot := filepath.Join("testdata", "..")
	repoRoot, err = filepath.Abs(repoRoot)
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, repoRoot, testHeadSHA, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) < 1 {
		t.Fatalf("plausible corpus must yield >=1 finding, got %d", len(findings))
	}
	if !strings.HasPrefix(findings[0].RuleID, "boar/") {
		t.Fatalf("rule_id %q", findings[0].RuleID)
	}
}

func TestCorpus_syntheticDeclaredExcludedFromActiveFindings(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	globs := []string{"testdata/kp235_probe.csv"}
	findings, err := findingsFromL1(raw, "/repo", testHeadSHA, globs)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 {
		t.Fatalf("findings %d", len(findings))
	}
	if !strings.HasSuffix(findings[0].RuleID, ".synthetic") {
		t.Fatalf("rule_id %q", findings[0].RuleID)
	}
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "DataBoar/keen-platypus",
		Mission:            "code-security",
		BaseSHA:            testHeadSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "diff",
		InstructionsDigest: strings.Repeat("b", 64),
		Tools: []kpreceipt.ToolRecord{{
			Name:     ToolName,
			Coverage: kpreceipt.CoverageCompleted,
		}},
		Egress: kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T00:00:00Z",
			FinishedAt: "2026-09-26T00:00:01Z",
		},
		Findings: findings,
	}
	if len(receipt.ActiveFindings()) != 0 {
		t.Fatalf("declared-synthetic findings must not gate: active %d", len(receipt.ActiveFindings()))
	}
	if receipt.Verdict() != kpreceipt.VerdictClean {
		t.Fatalf("verdict %q want clean", receipt.Verdict())
	}
}
