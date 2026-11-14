package kpinventory

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"sort"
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

func schemaEnumValues(t *testing.T, schemaPath string, defName string) []string {
	t.Helper()
	b, err := os.ReadFile(schemaPath)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	defs, ok := doc["$defs"].(map[string]any)
	if !ok {
		t.Fatalf("%s: missing $defs", schemaPath)
	}
	def, ok := defs[defName].(map[string]any)
	if !ok {
		t.Fatalf("%s: missing def %s", schemaPath, defName)
	}
	raw, ok := def["enum"].([]any)
	if !ok {
		t.Fatalf("%s: %s.enum missing", schemaPath, defName)
	}
	out := make([]string, 0, len(raw))
	for _, v := range raw {
		s, ok := v.(string)
		if !ok {
			t.Fatalf("non-string enum value in %s", defName)
		}
		out = append(out, s)
	}
	sort.Strings(out)
	return out
}

func goEnumStrings(vals []string) []string {
	out := append([]string{}, vals...)
	sort.Strings(out)
	return out
}

func TestHostToolNameSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-inventory.v1.schema.json")
	want := goEnumStrings(AllHostToolNames)
	got := schemaEnumValues(t, schema, "host_tool_name")
	if len(got) != len(want) {
		t.Fatalf("host_tool_name enum len %d vs Go %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("host_tool_name[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestSignalCategorySchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-inventory.v1.schema.json")
	want := goEnumStrings(AllSignalCategories)
	got := schemaEnumValues(t, schema, "signal_category")
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("signal_category[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}
