package kpreceipt

import (
	"encoding/json"
	"strings"
	"testing"
)

func assertNeverCleanCompleteVerdict(t *testing.T, payload string) {
	t.Helper()
	receipt, err := ParseRunReceipt(strings.NewReader(payload))
	if err != nil {
		return
	}
	if receipt.Verdict() == VerdictClean && receipt.Complete() {
		t.Fatalf("must not yield clean+complete; verdict=%s complete=%v tools=%d findings=%d",
			receipt.Verdict(), receipt.Complete(), len(receipt.Tools), len(receipt.Findings))
	}
}

func TestPeerProbe_toolsCaseVariantHidesFailedCoverage(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_incomplete_failed_tool.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	tools, _ := doc["tools"].([]any)
	doc["Tools"] = []any{
		map[string]any{
			"name":     "semgrep",
			"version":  "1.0.0",
			"coverage": "completed",
		},
	}
	doc["tools"] = tools
	assertNeverCleanCompleteVerdict(t, mustJSON(t, doc))
}

func TestPeerProbe_egressCaseVariantHidesExternalOptIn(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	doc["egress"] = map[string]any{
		"state":    "external_opt_in",
		"provider": "openai",
		"model":    "gpt-4",
		"tier":     "paid",
	}
	doc["EGRESS"] = map[string]any{"state": "local_only"}
	assertNeverCleanCompleteVerdict(t, mustJSON(t, doc))
}

func TestPeerProbe_unicodeFoldDuplicateFindingsLongS(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	doc["finding\u017f"] = []any{}
	assertNeverCleanCompleteVerdict(t, mustJSON(t, doc))
}

func TestPeerProbe_wrongCaseSchemaVersionAndLocationKeys(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	mut := string(raw)
	mut = strings.Replace(mut, `"schema_version"`, `"Schema_Version"`, 1)
	_, err := ParseRunReceipt(strings.NewReader(mut))
	if err == nil || !strings.Contains(err.Error(), "must be spelled exactly") {
		t.Fatalf("schema_version: %v", err)
	}
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	findings, _ := doc["findings"].([]any)
	f0, _ := findings[0].(map[string]any)
	loc, _ := f0["location"].(map[string]any)
	loc["Location"] = loc["location"]
	loc["Path"] = loc["path"]
	_, err = ParseRunReceipt(strings.NewReader(mustJSON(t, doc)))
	if err == nil {
		t.Fatal("expected location case-variant rejection")
	}
}

func TestOptionalObjectKeys_rejectJSONNull(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	for _, key := range []string{"harness", "usage", "model", "claims_dropped"} {
		t.Run(key, func(t *testing.T) {
			var doc map[string]any
			if err := json.Unmarshal(raw, &doc); err != nil {
				t.Fatal(err)
			}
			doc[key] = nil
			_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, doc)))
			if err == nil {
				t.Fatal("expected null rejection")
			}
			if !strings.Contains(err.Error(), "must not be null") && !strings.Contains(err.Error(), "null value") {
				t.Fatalf("got %v", err)
			}
		})
	}
}
