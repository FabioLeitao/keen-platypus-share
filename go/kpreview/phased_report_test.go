package kpreview

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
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

// ---- keen-platypus#464 (docs/desenho/5.4.md, D5.4-11 a D5.4-13) ----

func loadPhasedFixture(t *testing.T, name string) []byte {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "testdata", name))
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func decodePhasedStrict(t *testing.T, b []byte) *PhasedReviewReport {
	t.Helper()
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	var r PhasedReviewReport
	if err := dec.Decode(&r); err != nil {
		t.Fatalf("decode: %v", err)
	}
	return &r
}

// D5.4-11: the validator accepts the new testdata and refuses the four broken variants.
func TestValidatePhasedReportSkippedAndCapped(t *testing.T) {
	good := loadPhasedFixture(t, "phased_report_skipped_capped.json")
	if err := ValidatePhasedReviewReport(decodePhasedStrict(t, good)); err != nil {
		t.Fatalf("testdata novo recusado: %v", err)
	}
	cases := []struct {
		name string
		edit func(r *PhasedReviewReport)
	}{
		{"code fora do enum", func(r *PhasedReviewReport) { r.SkippedFiles[0].Code = "outro" }},
		{"cap fora do enum", func(r *PhasedReviewReport) { r.CappedClaims[1].Cap = "outro" }},
		{"per_answer sem stage", func(r *PhasedReviewReport) { r.CappedClaims[0].Stage = "" }},
		{"skipped_by_cap diferente de len(capped_claims)", func(r *PhasedReviewReport) {
			r.CappedClaims = r.CappedClaims[:1]
		}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := decodePhasedStrict(t, good)
			tc.edit(r)
			if err := ValidatePhasedReviewReport(r); err == nil {
				t.Fatalf("%s: aceito", tc.name)
			}
		})
	}
}

func schemaDefEnum(t *testing.T, defName, field string) []string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(repoSchemasDir(t), "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Properties map[string]struct {
				Enum []any `json:"enum"`
			} `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	def, ok := doc.Defs[defName]
	if !ok {
		t.Fatalf("schema sem $defs.%s", defName)
	}
	prop, ok := def.Properties[field]
	if !ok || len(prop.Enum) == 0 {
		t.Fatalf("schema sem enum em $defs.%s.%s", defName, field)
	}
	return anyStrings(prop.Enum)
}

func assertSameStrings(t *testing.T, what string, schema, goVals []string) {
	t.Helper()
	sort.Strings(goVals)
	if strings.Join(schema, ",") != strings.Join(goVals, ",") {
		t.Fatalf("%s: schema %v, Go %v", what, schema, goVals)
	}
}

// D5.4-12: the code and cap enums are the same in the schema and in Go.
func TestPhasedReportSkipAndCapSchemaParity(t *testing.T) {
	var codes, caps []string
	for _, v := range AllPhasedSkipCodes() {
		codes = append(codes, string(v))
	}
	for _, v := range AllPhasedCapKinds() {
		caps = append(caps, string(v))
	}
	assertSameStrings(t, "skipped_file.code", schemaDefEnum(t, "skipped_file", "code"), codes)
	assertSameStrings(t, "capped_claim.cap", schemaDefEnum(t, "capped_claim", "cap"), caps)
}

// D5.4-13: a report written before the change (no skipped_files, no capped_claims) stays valid.
func TestValidatePhasedReportOldShapeStillValid(t *testing.T) {
	r := decodePhasedStrict(t, loadPhasedFixture(t, "phased_report_minimal.json"))
	if err := ValidatePhasedReviewReport(r); err != nil {
		t.Fatalf("relatório antigo recusado: %v", err)
	}
}

// ---- keen-platypus#465 (docs/desenho/5.5.md, D5.5-12) ----

// D5.5-12: calls[] and opinions[] fields are accepted; bad enums and an oversized model are refused.
func TestValidatePhasedReportModelsAndOpinions(t *testing.T) {
	good := loadPhasedFixture(t, "phased_report_models.json")
	if err := ValidatePhasedReviewReport(decodePhasedStrict(t, good)); err != nil {
		t.Fatalf("testdata recusado: %v", err)
	}
	str := func(s string) *string { return &s }
	cases := []struct {
		name string
		edit func(r *PhasedReviewReport)
	}{
		{"kind fora do enum", func(r *PhasedReviewReport) { r.Claims[0].Opinions[0].Kind = "outro" }},
		{"usage_source fora do enum", func(r *PhasedReviewReport) { r.Calls[0].UsageSource = str("outro") }},
		{"model_source fora do enum", func(r *PhasedReviewReport) { r.Calls[0].ModelSource = str("outro") }},
		{"proxy_join fora do enum", func(r *PhasedReviewReport) { r.Calls[1].ProxyJoin = str("outro") }},
		{"models_responded com item > 128", func(r *PhasedReviewReport) {
			r.Calls[0].ModelsResponded = []string{strings.Repeat("m", 129)}
		}},
		{"opinion com item > 128", func(r *PhasedReviewReport) {
			r.Claims[0].Opinions[1].ModelsResponded = []string{strings.Repeat("m", 129)}
		}},
		{"opinion model_source fora do enum", func(r *PhasedReviewReport) { r.Claims[0].Opinions[0].ModelSource = "outro" }},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			r := decodePhasedStrict(t, good)
			tc.edit(r)
			if err := ValidatePhasedReviewReport(r); err == nil {
				t.Fatalf("%s: aceito", tc.name)
			}
		})
	}
}

func TestPhasedReportModelEnumsSchemaParity(t *testing.T) {
	toS := func(n int, at func(int) string) []string {
		out := make([]string, n)
		for i := range out {
			out[i] = at(i)
		}
		return out
	}
	k, u, m, p := AllPhasedOpinionKinds(), AllPhasedUsageSources(), AllPhasedModelSources(), AllPhasedProxyJoins()
	assertSameStrings(t, "opinion.kind", schemaDefEnum(t, "opinion", "kind"), toS(len(k), func(i int) string { return string(k[i]) }))
	assertSameStrings(t, "call.usage_source", schemaDefEnum(t, "call", "usage_source"), toS(len(u), func(i int) string { return string(u[i]) }))
	assertSameStrings(t, "call.model_source", schemaDefEnum(t, "call", "model_source"), toS(len(m), func(i int) string { return string(m[i]) }))
	assertSameStrings(t, "opinion.model_source", schemaDefEnum(t, "opinion", "model_source"), toS(len(m), func(i int) string { return string(m[i]) }))
	assertSameStrings(t, "call.proxy_join", schemaDefEnum(t, "call", "proxy_join"), toS(len(p), func(i int) string { return string(p[i]) }))
}
