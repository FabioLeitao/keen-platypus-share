package kpbaseline

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func repoSchemasDir(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "..", "..", "schemas")
}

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
	dir := repoSchemasDir(t)
	baseline := filepath.Join(dir, "kp-baseline.v1.schema.json")
	suppressions := filepath.Join(dir, "kp-suppressions.v1.schema.json")
	checks := []struct {
		schema string
		path   []string
		want   int
	}{
		{baseline, []string{"$defs", "baseline_entry", "properties", "rule_id"}, MaxLenRuleID},
		{baseline, []string{"$defs", "baseline_entry", "properties", "tool"}, MaxLenToolName},
		{baseline, []string{"$defs", "baseline_entry", "properties", "path"}, MaxLenFindingPath},
		{baseline, []string{"$defs", "baseline_entry", "properties", "note"}, MaxLenBaselineNote},
		{suppressions, []string{"$defs", "suppression_entry", "properties", "reason"}, MaxLenSuppressionWhy},
		{suppressions, []string{"$defs", "suppression_entry", "properties", "owner"}, MaxLenSuppressionOwn},
	}
	for _, c := range checks {
		got := schemaFieldMaxLength(t, c.schema, c.path)
		if got != c.want {
			t.Fatalf("%v: schema maxLength %d go %d", c.path, got, c.want)
		}
	}
}
