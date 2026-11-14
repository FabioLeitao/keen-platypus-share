package kpreceipt

import (
	"strings"
	"testing"
)

// P1: clean requires at least one completed tool; all not_applicable with zero findings is incomplete.
func TestProbeP1_CleanRequiresCompletedToolCoverage(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	for i := range receipt.Tools {
		receipt.Tools[i].Coverage = CoverageNotApplicable
	}
	if receipt.Verdict() != VerdictIncomplete {
		t.Fatalf("all not_applicable: got verdict %q want incomplete", receipt.Verdict())
	}
	receipt.Tools[0].Coverage = CoverageCompleted
	if receipt.Verdict() != VerdictClean {
		t.Fatalf("one completed + rest not_applicable: got verdict %q want clean", receipt.Verdict())
	}
}

// P14/P15: dismissed findings do not drive findings verdict; inconclusive does.
func TestProbeP14_DismissedOnlyFindingYieldsCleanVerdict(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Findings[0].CandidateState = CandidateDismissed
	if len(receipt.Findings) != 1 {
		t.Fatal("expected one stored finding")
	}
	if len(receipt.ActiveFindings()) != 0 {
		t.Fatalf("ActiveFindings: got %d want 0", len(receipt.ActiveFindings()))
	}
	if receipt.HasFindings() {
		t.Fatal("HasFindings should be false when only dismissed")
	}
	if receipt.Verdict() != VerdictClean {
		t.Fatalf("verdict: got %q want clean", receipt.Verdict())
	}
}

func TestProbeP15_InconclusiveOnlyFindingYieldsFindingsVerdict(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Findings[0].CandidateState = CandidateInconclusive
	if !receipt.HasFindings() {
		t.Fatal("HasFindings should be true for inconclusive")
	}
	if receipt.Verdict() != VerdictFindings {
		t.Fatalf("verdict: got %q want findings", receipt.Verdict())
	}
}
