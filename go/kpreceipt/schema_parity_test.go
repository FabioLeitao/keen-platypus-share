package kpreceipt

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
	// go/kpreceipt -> repo root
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

func goEnumStrings[T ~string](vals []T) []string {
	out := make([]string, len(vals))
	for i, v := range vals {
		out[i] = string(v)
	}
	sort.Strings(out)
	return out
}

func TestCoverageStateSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-run-receipt.v1.schema.json")
	want := goEnumStrings(AllCoverageStates)
	got := schemaEnumValues(t, schema, "coverage_state")
	if len(got) != len(want) {
		t.Fatalf("coverage_state enum len %d vs Go %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("coverage_state[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestEgressStateSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-run-receipt.v1.schema.json")
	want := goEnumStrings(AllEgressStates)
	got := schemaEnumValues(t, schema, "egress_state")
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("egress_state[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestCandidateStateSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-finding.v1.schema.json")
	want := goEnumStrings(AllCandidateStates)
	got := schemaEnumValues(t, schema, "candidate_state")
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("candidate_state[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestConfirmationSourceSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-finding.v1.schema.json")
	want := goEnumStrings(AllConfirmationSources)
	got := schemaEnumValues(t, schema, "confirmation_source")
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("confirmation_source[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}
