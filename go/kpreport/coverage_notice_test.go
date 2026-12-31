package kpreport

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func receiptWithRow(t *testing.T, row kpreceipt.ToolRecord) *kpreceipt.RunReceipt {
	t.Helper()
	receipt := loadReceipt(t, "receipt_clean.json")
	receipt.Tools = append(receipt.Tools, row)
	return receipt
}

var eolRow = kpreceipt.ToolRecord{
	Name:           kpreceipt.ToolBaseImageEOL,
	Coverage:       kpreceipt.CoverageNotRun,
	CoverageReason: "advisory data may be incomplete: base image EOL: Dockerfile:1 debian:buster|<b>",
}

func TestMarkdown_coverageNoticeInBothLanguages(t *testing.T) {
	md := RenderMarkdown(receiptWithRow(t, eolRow), Options{})
	for _, want := range []string{
		"## Coverage notices",
		"past end of life",
		"fora de suporte (EOL)",
		"`advisory data may be incomplete: base image EOL: Dockerfile:1 debian:buster\\|<b>`",
	} {
		if !strings.Contains(md, want) {
			t.Fatalf("missing %q in:\n%s", want, md)
		}
	}
	if strings.Contains(md, "**Verdict:** `clean`") {
		t.Fatal("clean verdict with an EOL base image")
	}
}

func TestSARIF_coverageNoticeInBothLanguages(t *testing.T) {
	raw, err := RenderSARIF(receiptWithRow(t, eolRow), Options{})
	if err != nil {
		t.Fatal(err)
	}
	var doc sarifDocument
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	run := doc.Runs[0]
	var notice string
	for _, inv := range run.Invocations {
		if inv.Properties["kp_tool"] == eolRow.Name {
			notice = inv.ToolExecutionNotifications[0].Message.Text
		}
	}
	if len(run.Results) != 1 || run.Results[0].RuleID != sarifRuleCoverageIncomplete {
		t.Fatalf("results %+v", run.Results)
	}
	// Code scanning shows results, not notifications, so both must carry it.
	for name, text := range map[string]string{"notification": notice, "result": run.Results[0].Message.Text} {
		for _, want := range []string{eolRow.CoverageReason, "past end of life", "fora de suporte (EOL)"} {
			if !strings.Contains(text, want) {
				t.Fatalf("%s misses %q: %q", name, want, text)
			}
		}
	}
}

func TestCoverageNotice_languagesAndUnjudged(t *testing.T) {
	md := RenderMarkdown(receiptWithRow(t, kpreceipt.ToolRecord{
		Name: kpreceipt.ToolLanguageCoverage, Coverage: kpreceipt.CoverageNotApplicable, CoverageReason: "seen: swift",
	}), Options{})
	if !strings.Contains(md, "`seen: swift`") || !strings.Contains(md, "linguagens") {
		t.Fatalf("language notice missing:\n%s", md)
	}
	md = RenderMarkdown(receiptWithRow(t, kpreceipt.ToolRecord{
		Name: kpreceipt.ToolBaseImageEOL, Coverage: kpreceipt.CoverageNotApplicable, CoverageReason: "not judged: x",
	}), Options{})
	if strings.Contains(md, "past end of life") || !strings.Contains(md, "`not judged: x`") {
		t.Fatalf("an unjudged image must not be called EOL:\n%s", md)
	}
}
