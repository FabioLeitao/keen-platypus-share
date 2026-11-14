package kpreview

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
	if defName == "" {
		raw, ok := doc["properties"].(map[string]any)
		if !ok {
			t.Fatal("properties")
		}
		st, ok := raw["status"].(map[string]any)
		if !ok {
			t.Fatal("status")
		}
		enum, ok := st["enum"].([]any)
		if !ok {
			t.Fatal("status enum")
		}
		return anyStrings(enum)
	}
	defs, ok := doc["$defs"].(map[string]any)
	if !ok {
		t.Fatalf("missing $defs")
	}
	def, ok := defs[defName].(map[string]any)
	if !ok {
		t.Fatalf("missing def %s", defName)
	}
	raw, ok := def["properties"].(map[string]any)
	if !ok {
		t.Fatalf("%s: properties", defName)
	}
	field := "severity"
	if defName == "claim" {
		// also check verdict below in separate test
	}
	st, ok := raw[field].(map[string]any)
	if !ok {
		t.Fatalf("%s.%s", defName, field)
	}
	enum, ok := st["enum"].([]any)
	if !ok {
		t.Fatal("enum")
	}
	return anyStrings(enum)
}

func anyStrings(vals []any) []string {
	out := make([]string, 0, len(vals))
	for _, v := range vals {
		s, ok := v.(string)
		if !ok {
			continue
		}
		out = append(out, s)
	}
	sort.Strings(out)
	return out
}

func goStatusStrings() []string {
	out := make([]string, len(AllPhasedReviewStatuses()))
	for i, v := range AllPhasedReviewStatuses() {
		out[i] = string(v)
	}
	sort.Strings(out)
	return out
}

func TestPhasedReportStatusSchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-phased-review-report.v1.schema.json")
	want := goStatusStrings()
	got := schemaEnumValues(t, schema, "")
	if len(got) != len(want) {
		t.Fatalf("status enum len %d vs Go %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("status[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestPhasedReportClaimSeveritySchemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	schema := filepath.Join(dir, "kp-phased-review-report.v1.schema.json")
	got := schemaEnumValues(t, schema, "claim")
	want := make([]string, len(AllPhasedClaimSeverities()))
	for i, v := range AllPhasedClaimSeverities() {
		want[i] = string(v)
	}
	sort.Strings(want)
	if len(got) != len(want) {
		t.Fatalf("severity enum len %d vs Go %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("severity[%d]: schema %q go %q", i, got[i], want[i])
		}
	}
}

func TestValidatePhasedReviewReportFixture(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	path := filepath.Join(filepath.Dir(file), "testdata", "phased_report_minimal.json")
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var r PhasedReviewReport
	if err := json.Unmarshal(b, &r); err != nil {
		t.Fatal(err)
	}
	if err := ValidatePhasedReviewReport(&r); err != nil {
		t.Fatal(err)
	}
}
