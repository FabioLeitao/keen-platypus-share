package kpreview

import (
	"bytes"
	"encoding/json"
	"fmt"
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

// ---- keen-platypus#498/#499 (docs/desenho/5.24.md e 5.25.md, D5.25-10) ----

// schemaDefItemsEnum reads the enum of the items of an array property of $defs.<def>.
func schemaDefItemsEnum(t *testing.T, defName, field string) []string {
	t.Helper()
	b, err := os.ReadFile(filepath.Join(repoSchemasDir(t), "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Properties map[string]struct {
				Items struct {
					Enum []any `json:"enum"`
				} `json:"items"`
			} `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	prop, ok := doc.Defs[defName].Properties[field]
	if !ok || len(prop.Items.Enum) == 0 {
		t.Fatalf("schema sem enum de itens em $defs.%s.%s", defName, field)
	}
	return anyStrings(prop.Items.Enum)
}

func enumStrings[T ~string](all []T) []string {
	out := make([]string, len(all))
	for i, v := range all {
		out[i] = string(v)
	}
	return out
}

// D5.25-10: the testdata with every new field passes; broken variants and broken invariants are refused.
func TestValidatePhasedReportSignalsAndOutcome(t *testing.T) {
	good := loadPhasedFixture(t, "phased_report_signals.json")
	if err := ValidatePhasedReviewReport(decodePhasedStrict(t, good)); err != nil {
		t.Fatalf("testdata recusado: %v", err)
	}
	str := func(s string) *string { return &s }
	cases := []struct {
		name string
		edit func(r *PhasedReviewReport)
	}{
		{"conclusivo com status partial", func(r *PhasedReviewReport) {
			r.Outcome.Conclusive = true
			r.Outcome.Reason = nil
			r.Outcome.Reasons = []string{}
		}},
		{"conclusivo com unanswered", func(r *PhasedReviewReport) {
			r.Status = "ok"
			r.Outcome.Conclusive = true
			r.Outcome.Reason = nil
			r.Outcome.Reasons = []string{}
		}},
		{"reason diferente de reasons[0]", func(r *PhasedReviewReport) { r.Outcome.Reason = str("budget_exhausted") }},
		{"não conclusivo sem reason", func(r *PhasedReviewReport) { r.Outcome.Reason = nil }},
		{"motivo fora do enum", func(r *PhasedReviewReport) { r.Outcome.Reasons[1] = "outro" }},
		{"state fora do enum", func(r *PhasedReviewReport) { r.Signals[0].State = "outro" }},
		{"not_evaluated sem reason", func(r *PhasedReviewReport) { r.Signals[1].Reason = nil }},
		{"reason fora de not_evaluated", func(r *PhasedReviewReport) { r.Signals[0].Reason = str("budget_exhausted") }},
		{"source fora do enum", func(r *PhasedReviewReport) { r.Signals[3].Source = "outro" }},
		{"severity do sinal fora do enum", func(r *PhasedReviewReport) { r.Signals[3].Severity = "CRITICAL" }},
		{"unanswered.reason fora do enum", func(r *PhasedReviewReport) { r.Unanswered[0].Reason = "outro" }},
		{"probe.result fora do enum", func(r *PhasedReviewReport) { r.Probe.Result = "outro" }},
		{"tier.breaker fora do enum", func(r *PhasedReviewReport) { r.Tiers[0].Breaker = "outro" }},
		{"calls[].failure fora do enum", func(r *PhasedReviewReport) { r.Calls[1].Failure = str("outro") }},
		{"chronic.runs abaixo de 2", func(r *PhasedReviewReport) { r.Outcome.Chronic.Runs = 1 }},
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

// D5.25-10: every testdata written before 5.24/5.25 still decodes strictly and validates.
func TestValidatePhasedReportOlderTestdataStillValid(t *testing.T) {
	for _, name := range []string{"phased_report_minimal.json", "phased_report_models.json", "phased_report_skipped_capped.json"} {
		if err := ValidatePhasedReviewReport(decodePhasedStrict(t, loadPhasedFixture(t, name))); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
}

// D5.25-10: the new enums of the Go contract equal the schema's.
func TestPhasedReportSignalEnumsSchemaParity(t *testing.T) {
	assertSameStrings(t, "signal.state", schemaDefEnum(t, "signal", "state"), enumStrings(AllPhasedSignalStates()))
	assertSameStrings(t, "signal.source", schemaDefEnum(t, "signal", "source"), enumStrings(AllPhasedSignalSources()))
	assertSameStrings(t, "signal.reason", schemaDefEnum(t, "signal", "reason"), enumStrings(AllPhasedSignalReasons()))
	assertSameStrings(t, "unanswered.reason", schemaDefEnum(t, "unanswered", "reason"), enumStrings(AllPhasedUnansweredReasons()))
	assertSameStrings(t, "outcome.reasons", schemaDefItemsEnum(t, "outcome", "reasons"), enumStrings(AllPhasedOutcomeReasons()))
	assertSameStrings(t, "probe.result", schemaDefEnum(t, "probe", "result"), enumStrings(AllPhasedProbeResults()))
	assertSameStrings(t, "tier.breaker", schemaDefEnum(t, "tier", "breaker"), enumStrings(AllPhasedBreakerStates()))
	assertSameStrings(t, "tier.breaker_class", schemaDefEnum(t, "tier", "breaker_class"), enumStrings(AllPhasedFailureClasses()))
	assertSameStrings(t, "call.failure", schemaDefEnum(t, "call", "failure"), enumStrings(AllPhasedFailureClasses()))
}

// phasedEdited is the signals testdata with edit applied to its decoded JSON; ok = it decodes strictly
// (no unknown field) and validates.
func phasedEdited(t *testing.T, edit func(doc map[string]any)) error {
	t.Helper()
	var doc map[string]any
	if err := json.Unmarshal(loadPhasedFixture(t, "phased_report_signals.json"), &doc); err != nil {
		t.Fatal(err)
	}
	edit(doc)
	b, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	var r PhasedReviewReport
	if err := dec.Decode(&r); err != nil {
		return fmt.Errorf("decode: %w", err)
	}
	return ValidatePhasedReviewReport(&r)
}

// D5.44-13: the four fields of the per-call cap in budget, and call_capped in unanswered[] and signals[].
func TestValidatePhasedReportCallCap(t *testing.T) {
	budget := func(extra map[string]any) func(doc map[string]any) {
		return func(doc map[string]any) {
			b := doc["budget"].(map[string]any)
			for k, v := range map[string]any{"call_cap_s": 12, "probe_cap_s": 4, "capped_calls": 2, "retried_calls": 1} {
				b[k] = v
			}
			for k, v := range extra {
				b[k] = v
			}
		}
	}
	if err := phasedEdited(t, budget(nil)); err != nil {
		t.Fatalf("budget com os campos do teto recusado: %v", err)
	}
	capped := func(doc map[string]any) {
		doc["unanswered"].([]any)[0].(map[string]any)["reason"] = "call_capped"
		doc["signals"].([]any)[1].(map[string]any)["reason"] = "call_capped"
	}
	if err := phasedEdited(t, capped); err != nil {
		t.Fatalf("call_capped recusado: %v", err)
	}
	bad := []struct {
		name  string
		extra map[string]any
	}{
		{"capped_calls negativo", map[string]any{"capped_calls": -1}},
		{"retried_calls negativo", map[string]any{"retried_calls": -1}},
		{"retried_calls maior que capped_calls", map[string]any{"capped_calls": 1, "retried_calls": 2}},
		{"call_cap_s 0", map[string]any{"call_cap_s": 0}},
		{"probe_cap_s 0", map[string]any{"probe_cap_s": 0}},
		{"campo desconhecido no budget", map[string]any{"outro": 1}},
	}
	for _, tc := range bad {
		t.Run(tc.name, func(t *testing.T) {
			if err := phasedEdited(t, budget(tc.extra)); err == nil {
				t.Fatalf("%s: aceito", tc.name)
			}
		})
	}
}

// D5.44-13: the budget fields of the Go contract equal the schema's.
func TestPhasedReportBudgetSchemaParity(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "schemas", "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Properties map[string]json.RawMessage `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	for _, f := range []string{"call_cap_s", "probe_cap_s", "capped_calls", "retried_calls"} {
		if _, ok := doc.Defs["budget"].Properties[f]; !ok {
			t.Fatalf("schema sem $defs.budget.%s", f)
		}
	}
}

// D5.36-39: stage1_s and llm_elapsed_s in budget, optional, integers >= 0, in the schema too.
func TestValidatePhasedReportStage1Budget(t *testing.T) {
	budget := func(extra map[string]any) func(doc map[string]any) {
		return func(doc map[string]any) {
			b := doc["budget"].(map[string]any)
			for k, v := range extra {
				b[k] = v
			}
		}
	}
	if err := phasedEdited(t, budget(map[string]any{"stage1_s": 12, "llm_elapsed_s": 200})); err != nil {
		t.Fatalf("budget com stage1_s e llm_elapsed_s recusado: %v", err)
	}
	if err := phasedEdited(t, budget(map[string]any{"stage1_s": 0, "llm_elapsed_s": 0})); err != nil {
		t.Fatalf("budget com zeros recusado: %v", err)
	}
	if err := phasedEdited(t, budget(nil)); err != nil {
		t.Fatalf("relatório antigo, sem os campos, recusado: %v", err)
	}
	for name, extra := range map[string]map[string]any{
		"stage1_s negativo":      {"stage1_s": -1},
		"llm_elapsed_s negativo": {"llm_elapsed_s": -1},
	} {
		t.Run(name, func(t *testing.T) {
			if err := phasedEdited(t, budget(extra)); err == nil {
				t.Fatalf("%s: aceito", name)
			}
		})
	}
	_, file, _, _ := runtime.Caller(0)
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "schemas", "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Defs map[string]struct {
			Properties map[string]json.RawMessage `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	for _, f := range []string{"stage1_s", "llm_elapsed_s"} {
		if _, ok := doc.Defs["budget"].Properties[f]; !ok {
			t.Fatalf("schema sem $defs.budget.%s", f)
		}
	}
}

// D5.45-23: budget.parallel and calls[].files are optional; reject 0 or negative.
func TestValidatePhasedReport545Parallel(t *testing.T) {
	parallel := func(extra map[string]any) func(doc map[string]any) {
		return func(doc map[string]any) {
			b := doc["budget"].(map[string]any)
			for k, v := range extra {
				b[k] = v
			}
			c := doc["calls"].([]any)[0].(map[string]any)
			c["files"] = 3
		}
	}
	if err := phasedEdited(t, parallel(map[string]any{"parallel": 4})); err != nil {
		t.Fatalf("budget.parallel=4 recusado: %v", err)
	}
	if err := phasedEdited(t, parallel(nil)); err != nil {
		t.Fatalf("relatório sem parallel recusado: %v", err)
	}
	for name, extra := range map[string]map[string]any{
		"parallel 0":   {"parallel": 0},
		"parallel -1":  {"parallel": -1},
		"call files 0": {},
	} {
		t.Run(name, func(t *testing.T) {
			edit := parallel(extra)
			if name == "call files 0" {
				edit = func(doc map[string]any) {
					c := doc["calls"].([]any)[0].(map[string]any)
					c["files"] = 0
				}
			}
			if err := phasedEdited(t, edit); err == nil {
				t.Fatalf("%s: aceito", name)
			}
		})
	}
	_, file, _, _ := runtime.Caller(0)
	b, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "schemas", "kp-phased-review-report.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	var sch struct {
		Defs map[string]struct {
			Properties map[string]json.RawMessage `json:"properties"`
		} `json:"$defs"`
	}
	if err := json.Unmarshal(b, &sch); err != nil {
		t.Fatal(err)
	}
	if _, ok := sch.Defs["budget"].Properties["parallel"]; !ok {
		t.Fatal("schema sem budget.parallel")
	}
	if _, ok := sch.Defs["call"].Properties["files"]; !ok {
		t.Fatal("schema sem call.files")
	}
}

// keen-platypus#533: the three optional counters of the syntax claim checks are read strictly, never
// negative; the two refuting ones never exceed counters.refuted together, syntax_unchecked never exceeds
// counters.confirmed.
func TestValidatePhasedReportSyntaxCounters(t *testing.T) {
	cases := []struct {
		name   string
		verd   string
		counts map[string]int
		okay   bool
	}{
		{"zeros", "refuted", map[string]int{"redaction_artifacts": 0, "syntax_false_positives": 0, "syntax_unchecked": 0}, true},
		{"one artifact", "refuted", map[string]int{"redaction_artifacts": 1}, true},
		{"one false positive", "refuted", map[string]int{"syntax_false_positives": 1}, true},
		{"one unchecked", "confirmed", map[string]int{"syntax_unchecked": 1}, true},
		{"refuting above refuted", "refuted", map[string]int{"redaction_artifacts": 1, "syntax_false_positives": 1}, false},
		{"artifact without refuted", "confirmed", map[string]int{"redaction_artifacts": 1}, false},
		{"unchecked without confirmed", "refuted", map[string]int{"syntax_unchecked": 1}, false},
		{"negative", "refuted", map[string]int{"syntax_false_positives": -1}, false},
	}
	for _, c := range cases {
		var doc map[string]any
		if err := json.Unmarshal(loadPhasedFixture(t, "phased_report_minimal.json"), &doc); err != nil {
			t.Fatal(err)
		}
		counters := doc["counters"].(map[string]any)
		doc["claims"].([]any)[0].(map[string]any)["verdict"] = c.verd
		counters["confirmed"], counters["refuted"] = 0, 0
		if c.verd == "refuted" {
			counters["refuted"] = 1
		} else {
			counters["confirmed"] = 1
		}
		for k, v := range c.counts {
			counters[k] = v
		}
		b, err := json.Marshal(doc)
		if err != nil {
			t.Fatal(err)
		}
		err = ValidatePhasedReviewReport(decodePhasedStrict(t, b))
		if c.okay && err != nil {
			t.Errorf("%s: refused: %v", c.name, err)
		}
		if !c.okay && err == nil {
			t.Errorf("%s: accepted", c.name)
		}
	}
}
