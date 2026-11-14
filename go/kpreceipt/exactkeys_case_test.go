package kpreceipt

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestParseRunReceipt_caseVariantFindingsHidesFinding_issue230(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	doc["Findings"] = []any{}
	out, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	_, err = ParseRunReceipt(strings.NewReader(string(out)))
	if err == nil {
		t.Fatal("expected rejection when canonical findings and case-variant Findings coexist")
	}
	if !strings.Contains(err.Error(), "case-variant duplicate") {
		t.Fatalf("got %v", err)
	}
	if !strings.Contains(err.Error(), "findings") || !strings.Contains(err.Error(), "Findings") {
		t.Fatalf("expected both spellings in error: %v", err)
	}
}

func TestParseRunReceipt_wrongCaseKeyOnly(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	findings, _ := doc["findings"].([]any)
	delete(doc, "findings")
	doc["FINDINGS"] = findings
	_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, doc)))
	if err == nil {
		t.Fatal("expected wrong-case findings rejection")
	}
	if !strings.Contains(err.Error(), "must be spelled exactly") || !strings.Contains(err.Error(), `"findings"`) {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_wrongCaseOptionalHarness(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_identity_1_1.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	h, ok := doc["harness"]
	if !ok {
		t.Fatal("golden missing harness")
	}
	delete(doc, "harness")
	doc["Harness"] = h
	_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, doc)))
	if err == nil {
		t.Fatal("expected wrong-case harness rejection")
	}
	if !strings.Contains(err.Error(), "must be spelled exactly") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_caseVariantNestedObjects(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name string
		mut  func(map[string]any)
	}{
		{
			name: "tools[0] Coverage",
			mut: func(m map[string]any) {
				tools, _ := m["tools"].([]any)
				tool, _ := tools[0].(map[string]any)
				tool["Coverage"] = tool["coverage"]
			},
		},
		{
			name: "egress State",
			mut: func(m map[string]any) {
				eg, _ := m["egress"].(map[string]any)
				eg["State"] = eg["state"]
			},
		},
		{
			name: "timings Started_at",
			mut: func(m map[string]any) {
				tm, _ := m["timings"].(map[string]any)
				tm["Started_at"] = tm["started_at"]
			},
		},
		{
			name: "findings[0] Rule_id",
			mut: func(m map[string]any) {
				findings, _ := m["findings"].([]any)
				f, _ := findings[0].(map[string]any)
				f["Rule_id"] = f["rule_id"]
			},
		},
		{
			name: "findings[0].location Path",
			mut: func(m map[string]any) {
				findings, _ := m["findings"].([]any)
				f, _ := findings[0].(map[string]any)
				loc, _ := f["location"].(map[string]any)
				loc["Path"] = loc["path"]
			},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name+"/variant", func(t *testing.T) {
			mut := cloneJSONMap(doc)
			tc.mut(mut)
			_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, mut)))
			if err == nil {
				t.Fatal("expected case-variant duplicate rejection")
			}
			if !strings.Contains(err.Error(), "case-variant duplicate") {
				t.Fatalf("got %v", err)
			}
		})
	}
}

func TestParseRunReceipt_wrongCaseUsageOnly(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	doc["USAGE"] = map[string]any{"input": 1}
	_, err := ParseRunReceipt(strings.NewReader(mustJSON(t, doc)))
	if err == nil {
		t.Fatal("expected wrong-case usage rejection")
	}
	if !strings.Contains(err.Error(), "must be spelled exactly") {
		t.Fatalf("got %v", err)
	}
}

func mustJSON(t *testing.T, doc map[string]any) string {
	t.Helper()
	out, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	return string(out)
}
