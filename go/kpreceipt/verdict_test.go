package kpreceipt

import (
	"strings"
	"testing"
)

func TestVerdictCleanOnlyWhenApplicableToolsCompletedAndNoFindings(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if receipt.Verdict() != VerdictClean {
		t.Fatalf("got %q", receipt.Verdict())
	}
}

func TestVerdictFindingsWhenToolsCompleted(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	if receipt.Verdict() != VerdictFindings {
		t.Fatalf("got %q", receipt.Verdict())
	}
}

func TestVerdict_incomplete_when_inventory_truncated(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.InventoryDigest = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	receipt.InventoryTruncated = true
	if receipt.Verdict() != VerdictIncomplete {
		t.Fatalf("truncated inventory must be incomplete, got %q", receipt.Verdict())
	}
	if receipt.Complete() {
		t.Fatal("truncated inventory must not be Complete()")
	}
}

func TestVerdictIncompleteWhenToolNotInstalled(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	receipt, err := ParseRunReceipt(strings.NewReader(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	receipt.Tools[0].Coverage = CoverageNotInstalled
	if receipt.Verdict() != VerdictIncomplete {
		t.Fatalf("got %q", receipt.Verdict())
	}
}
