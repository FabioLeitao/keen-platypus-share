package kpreceipt

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func schemaFieldMaxLength(t *testing.T, schemaPath string, path []string) int {
	t.Helper()
	b, err := os.ReadFile(schemaPath)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	cur := doc
	for i := 0; i < len(path); i++ {
		key := path[i]
		if i == len(path)-1 {
			field, ok := cur[key].(map[string]any)
			if !ok {
				t.Fatalf("%s: not an object", key)
			}
			ml, ok := field["maxLength"].(float64)
			if !ok {
				t.Fatalf("%s: maxLength missing", key)
			}
			return int(ml)
		}
		next, ok := cur[key].(map[string]any)
		if !ok {
			t.Fatalf("missing %s in path %v", key, path)
		}
		cur = next
	}
	t.Fatal("empty path")
	return 0
}

func TestStringLimitSchemaParity(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	dir := filepath.Join(filepath.Dir(file), "..", "..", "schemas")
	receipt := filepath.Join(dir, "kp-run-receipt.v1.schema.json")
	finding := filepath.Join(dir, "kp-finding.v1.schema.json")
	checks := []struct {
		schema string
		path   []string
		want   int
	}{
		{receipt, []string{"properties", "repo"}, MaxLenRepo},
		{receipt, []string{"properties", "mission"}, MaxLenMission},
		{receipt, []string{"properties", "scope"}, MaxLenScope},
		{receipt, []string{"$defs", "tool_record", "properties", "name"}, MaxLenToolName},
		{receipt, []string{"$defs", "tool_record", "properties", "version"}, MaxLenToolVersion},
		{receipt, []string{"$defs", "tool_record", "properties", "path"}, MaxLenToolPath},
		{finding, []string{"properties", "rule_id"}, MaxLenRuleID},
		{finding, []string{"properties", "candidate_reason"}, MaxLenCandidateReason},
		{finding, []string{"$defs", "location", "properties", "path"}, MaxLenFindingPath},
		{finding, []string{"$defs", "confirmation_entry", "properties", "evidence"}, MaxLenConfirmationEvidence},
	}
	for _, c := range checks {
		got := schemaFieldMaxLength(t, c.schema, c.path)
		if got != c.want {
			t.Fatalf("%v: schema maxLength %d go %d", c.path, got, c.want)
		}
	}
}
