package kpreport

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestSarifValidatesAgainstMinimalSchemaSubset(t *testing.T) {
	receipt := loadReceipt(t, "receipt_with_findings.json")
	raw, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]interface{}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	if doc["version"] != "2.1.0" {
		t.Fatalf("version %v", doc["version"])
	}
	schema, _ := doc["$schema"].(string)
	if !strings.Contains(schema, "sarif") {
		t.Fatalf("$schema %q", schema)
	}
	runs, ok := doc["runs"].([]interface{})
	if !ok || len(runs) == 0 {
		t.Fatal("runs required")
	}
	run0, ok := runs[0].(map[string]interface{})
	if !ok {
		t.Fatal("run shape")
	}
	tool, _ := run0["tool"].(map[string]interface{})
	driver, _ := tool["driver"].(map[string]interface{})
	if driver["name"] == nil || driver["name"] == "" {
		t.Fatal("tool.driver.name required")
	}
	inv, _ := run0["invocations"].([]interface{})
	if len(inv) != len(receipt.Tools) {
		t.Fatalf("invocations %d want %d tools", len(inv), len(receipt.Tools))
	}
	results, _ := run0["results"].([]interface{})
	if len(results) != len(receipt.Findings) {
		t.Fatalf("results %d want %d stored findings", len(results), len(receipt.Findings))
	}
	for i, r := range results {
		rm, ok := r.(map[string]interface{})
		if !ok {
			t.Fatalf("result %d", i)
		}
		if rm["ruleId"] == nil || rm["ruleId"] == "" {
			t.Fatalf("result %d missing ruleId", i)
		}
		locs, _ := rm["locations"].([]interface{})
		if len(locs) == 0 {
			t.Fatalf("result %d missing locations", i)
		}
	}
}

func TestGoldenSARIF_receiptWithFindings(t *testing.T) {
	receipt := loadReceipt(t, "receipt_with_findings.json")
	raw, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	assertGolden(t, "receipt_with_findings.sarif.json", string(raw))
}

func TestSARIF_incompleteRun_recordsInvocationSuccess(t *testing.T) {
	receipt := loadReceipt(t, "receipt_incomplete_failed_tool.json")
	raw, err := RenderSARIF(receipt, Options{})
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]interface{}
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	runs := doc["runs"].([]interface{})
	run0 := runs[0].(map[string]interface{})
	inv := run0["invocations"].([]interface{})
	var sawFailed bool
	for _, item := range inv {
		m := item.(map[string]interface{})
		props, _ := m["properties"].(map[string]interface{})
		if props["kp_coverage"] == "failed" {
			sawFailed = true
			if m["executionSuccessful"] == true {
				t.Fatal("failed tool must not be executionSuccessful")
			}
		}
	}
	if !sawFailed {
		t.Fatal("expected invocation with kp_coverage failed")
	}
	if receipt.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", receipt.Verdict())
	}
}
