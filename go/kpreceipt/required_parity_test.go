package kpreceipt

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"testing"
)

type requiredLevel struct {
	name string
	keys []string
}

func goRequiredLevels() []requiredLevel {
	return []requiredLevel{
		{name: "run_receipt_root", keys: receiptRequiredKeys},
		{name: "tool_record", keys: toolRecordRequiredKeys},
		{name: "egress_record", keys: egressRecordRequiredKeys},
		{name: "timings", keys: timingsRequiredKeys},
		{name: "harness_record", keys: harnessRecordRequiredKeys},
		{name: "finding", keys: findingRequiredKeys},
		{name: "location", keys: locationRequiredKeys},
		{name: "claims_dropped", keys: claimsDroppedRequiredKeys},
	}
}

func schemaRequiredList(t *testing.T, doc map[string]any, path ...string) []string {
	t.Helper()
	cur := doc
	for _, p := range path {
		next, ok := cur[p].(map[string]any)
		if !ok {
			t.Fatalf("missing %s in %v", p, path)
		}
		cur = next
	}
	raw, ok := cur["required"].([]any)
	if !ok {
		t.Fatalf("%v: missing required array", path)
	}
	out := make([]string, 0, len(raw))
	for _, v := range raw {
		s, ok := v.(string)
		if !ok {
			t.Fatalf("non-string required entry")
		}
		out = append(out, s)
	}
	sort.Strings(out)
	return out
}

func TestRequiredKeys_goMatchesSchema(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	dir := filepath.Join(filepath.Dir(file), "..", "..", "schemas")
	receiptPath := filepath.Join(dir, "kp-run-receipt.v1.schema.json")
	findingPath := filepath.Join(dir, "kp-finding.v1.schema.json")
	receiptDoc := readSchemaDoc(t, receiptPath)
	findingDoc := readSchemaDoc(t, findingPath)

	schemaLevels := map[string][]string{
		"run_receipt_root": schemaRequiredList(t, receiptDoc),
		"tool_record":      schemaRequiredList(t, receiptDoc, "$defs", "tool_record"),
		"egress_record":    schemaRequiredList(t, receiptDoc, "$defs", "egress_record"),
		"timings":          schemaRequiredList(t, receiptDoc, "$defs", "timings"),
		"harness_record":   schemaRequiredList(t, receiptDoc, "$defs", "harness_record"),
		"finding":          schemaRequiredList(t, findingDoc),
		"location":         schemaRequiredList(t, findingDoc, "$defs", "location"),
		"claims_dropped":   schemaRequiredList(t, receiptDoc, "properties", "claims_dropped"),
	}

	for _, lvl := range goRequiredLevels() {
		want := schemaLevels[lvl.name]
		got := append([]string(nil), lvl.keys...)
		sort.Strings(got)
		if len(got) != len(want) {
			t.Fatalf("%s: Go knows %d required keys, schema declares %d", lvl.name, len(got), len(want))
		}
		for i := range want {
			if got[i] != want[i] {
				t.Fatalf("%s: Go %q schema %q", lvl.name, got[i], want[i])
			}
		}
	}
}

func readSchemaDoc(t *testing.T, path string) map[string]any {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	return doc
}

type requiredMutation struct {
	label string
	apply func(map[string]any) error
}

func TestRequiredKeys_missingOrNullRejected(t *testing.T) {
	goldens := []string{"receipt_clean.json", "receipt_with_findings.json"}
	for _, g := range goldens {
		raw := readFile(t, testdataPath(t, g))
		var doc map[string]any
		if err := json.Unmarshal(raw, &doc); err != nil {
			t.Fatal(err)
		}
		for _, key := range receiptRequiredKeys {
			t.Run(g+"/missing/"+key, func(t *testing.T) {
				mut := cloneJSONMap(doc)
				delete(mut, key)
				assertParseFails(t, mut)
			})
			if key == "findings" || key == "tools" {
				t.Run(g+"/null/"+key, func(t *testing.T) {
					mut := cloneJSONMap(doc)
					mut[key] = nil
					assertParseFails(t, mut)
				})
			}
		}
		if g == "receipt_with_findings.json" {
			for _, key := range toolRecordRequiredKeys {
				t.Run(g+"/tools[0]/missing/"+key, func(t *testing.T) {
					mut := cloneJSONMap(doc)
					tools, _ := mut["tools"].([]any)
					tool, _ := tools[0].(map[string]any)
					delete(tool, key)
					assertParseFails(t, mut)
				})
			}
			for _, key := range findingRequiredKeys {
				t.Run(g+"/findings[0]/missing/"+key, func(t *testing.T) {
					mut := cloneJSONMap(doc)
					findings, _ := mut["findings"].([]any)
					finding, _ := findings[0].(map[string]any)
					delete(finding, key)
					assertParseFails(t, mut)
				})
			}
			for _, key := range locationRequiredKeys {
				t.Run(g+"/findings[0]/location/missing/"+key, func(t *testing.T) {
					mut := cloneJSONMap(doc)
					findings, _ := mut["findings"].([]any)
					finding, _ := findings[0].(map[string]any)
					loc, _ := finding["location"].(map[string]any)
					delete(loc, key)
					assertParseFails(t, mut)
				})
			}
		}
	}
}

func assertParseFails(t *testing.T, doc map[string]any) {
	t.Helper()
	out, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	_, err = ParseRunReceipt(strings.NewReader(string(out)))
	if err == nil {
		t.Fatal("expected parse error")
	}
}

func cloneJSONMap(m map[string]any) map[string]any {
	b, err := json.Marshal(m)
	if err != nil {
		panic(err)
	}
	var out map[string]any
	if err := json.Unmarshal(b, &out); err != nil {
		panic(err)
	}
	return out
}

func TestParseRunReceipt_missingFindingsRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	delete(doc, "findings")
	out, _ := json.Marshal(doc)
	_, err := ParseRunReceipt(strings.NewReader(string(out)))
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestParseRunReceipt_nullFindingsRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	doc["findings"] = nil
	out, _ := json.Marshal(doc)
	_, err := ParseRunReceipt(strings.NewReader(string(out)))
	if err == nil {
		t.Fatal("expected error")
	}
}
