package kpprivacy

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

const testHeadSHA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

// Synthetic literals embedded in the probe CSV (see testdata/l1/PROBE.md) — must never leak into receipts.
var kp235ProbeLiterals = []string{
	"kp235fixture@example.invalid",
	"52998224725",
}

func TestFindingsFromL1Golden_fragment(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, "/repo", testHeadSHA, nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 {
		t.Fatalf("findings %d", len(findings))
	}
	f := findings[0]
	if f.RuleID != "boar/LGPD_CPF_EMAIL_PHONE_BR" {
		t.Fatalf("rule_id %q", f.RuleID)
	}
	if f.Tool != ToolName {
		t.Fatalf("tool %q", f.Tool)
	}
	if f.Location.Path != "testdata/kp235_probe.csv" {
		t.Fatalf("path %q", f.Location.Path)
	}
	if f.Location.StartLine != 1 || f.Location.EndLine != 1 {
		t.Fatalf("lines start=%d end=%d", f.Location.StartLine, f.Location.EndLine)
	}
	if f.CandidateState != kpreceipt.CandidateSuspected {
		t.Fatalf("state %q", f.CandidateState)
	}
}

func TestSerializedReceiptContainsNoPIILiteral(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, "/repo", testHeadSHA, nil)
	if err != nil {
		t.Fatal(err)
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
			Version:  "1.8.0-rc",
			Coverage: kpreceipt.CoverageCompleted,
		}},
		Egress: kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T00:00:00Z",
			FinishedAt: "2026-09-26T00:00:01Z",
		},
		Findings: findings,
	}
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
	blob, err := json.Marshal(receipt)
	if err != nil {
		t.Fatal(err)
	}
	text := string(blob)
	for _, lit := range kp235ProbeLiterals {
		if strings.Contains(text, lit) {
			t.Fatalf("receipt must not contain probe literal %q", lit)
		}
	}
}

func TestFindingsFromL1_syntheticSuffix(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	globs := []string{"testdata/kp235_probe.csv"}
	findings, err := findingsFromL1(raw, "/repo", testHeadSHA, globs)
	if err != nil {
		t.Fatal(err)
	}
	if findings[0].RuleID != "boar/LGPD_CPF_EMAIL_PHONE_BR.synthetic" {
		t.Fatalf("rule_id %q", findings[0].RuleID)
	}
}

func TestFindingsFromL1_rejectsForbiddenValueField(t *testing.T) {
	payload := map[string]interface{}{
		"contract_version": pinnedL1ContractVersion,
		"kind":             "metadata_manifest",
		"plane":            "L1",
		"findings": []map[string]interface{}{
			{
				"finding_id":  "filesystem#0",
				"pattern":     "EMAIL",
				"source_type": "filesystem",
				"value":       "secret",
			},
		},
	}
	raw, _ := json.Marshal(payload)
	if _, err := findingsFromL1(raw, "/repo", testHeadSHA, nil); err == nil {
		t.Fatal("expected error for forbidden value field")
	}
}
