package kpreport

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func loadReceipt(t *testing.T, name string) *kpreceipt.RunReceipt {
	t.Helper()
	path := filepath.Join("..", "kpreceipt", "testdata", name)
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	receipt, err := kpreceipt.ParseRunReceipt(f)
	if err != nil {
		t.Fatal(err)
	}
	return receipt
}

func TestReport_incompleteShowsCoverageNotClean(t *testing.T) {
	receipt := loadReceipt(t, "receipt_incomplete_failed_tool.json")
	md := RenderMarkdown(receipt, Options{})
	if receipt.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("fixture verdict %q", receipt.Verdict())
	}
	lower := strings.ToLower(md)
	if !strings.Contains(lower, "incomplete") {
		t.Fatalf("markdown must state incomplete verdict:\n%s", md)
	}
	if !strings.Contains(md, "failed") {
		t.Fatal("markdown must show failed tool coverage")
	}
	if strings.Contains(md, "**Verdict:** `clean`") {
		t.Fatal("incomplete run must not show clean verdict")
	}
	if strings.Contains(lower, "no security issues") {
		t.Fatal("incomplete run must not claim no security issues")
	}
	if !strings.Contains(md, "## Tool coverage") {
		t.Fatal("missing coverage section")
	}
}

func TestReport_zeroFindingsAlwaysShowsCoverage(t *testing.T) {
	receipt := loadReceipt(t, "receipt_clean.json")
	if len(receipt.Findings) != 0 {
		t.Fatalf("fixture findings %d", len(receipt.Findings))
	}
	md := RenderMarkdown(receipt, Options{})
	if !strings.Contains(md, "## Tool coverage") {
		t.Fatal("zero findings must still include coverage table")
	}
	if !strings.Contains(md, "semgrep") || !strings.Contains(md, "completed") {
		t.Fatalf("expected semgrep completed in coverage:\n%s", md)
	}
	if !strings.Contains(md, "gitleaks") || !strings.Contains(md, "plicable") {
		t.Fatalf("expected gitleaks not_applicable:\n%s", md)
	}
}

func TestGoldenMarkdown_receiptClean(t *testing.T) {
	receipt := loadReceipt(t, "receipt_clean.json")
	assertGolden(t, "receipt_clean.md", RenderMarkdown(receipt, Options{}))
}

func TestGoldenMarkdown_receiptIncompleteFailedTool(t *testing.T) {
	receipt := loadReceipt(t, "receipt_incomplete_failed_tool.json")
	assertGolden(t, "receipt_incomplete_failed_tool.md", RenderMarkdown(receipt, Options{}))
}

func assertGolden(t *testing.T, name string, got string) {
	t.Helper()
	path := filepath.Join("testdata", "golden", name)
	want, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("golden %s: %v (run tests after generating goldens)", path, err)
	}
	if strings.TrimSpace(got) != strings.TrimSpace(string(want)) {
		t.Fatalf("golden mismatch %s\n--- got ---\n%s\n--- want ---\n%s", name, got, string(want))
	}
}
