package kpreview

import (
	"encoding/json"
	"strings"
	"testing"
)

// 5.36 (keen-platypus#515): outcome.stage1 and outcome.llm, optional, from the enums; the schema agrees.

func TestPhasedStagesSchemaParity(t *testing.T) {
	assertSameStrings(t, "outcome_stage1.state", schemaDefEnum(t, "outcome_stage1", "state"), enumStrings(AllPhasedStage1States()))
	assertSameStrings(t, "outcome_llm.state", schemaDefEnum(t, "outcome_llm", "state"), enumStrings(AllPhasedLLMStates()))
	assertSameStrings(t, "outcome_llm.reason", schemaDefEnum(t, "outcome_llm", "reason"), enumStrings(AllPhasedOutcomeReasons()))
}

// phasedWithStages: the signals fixture with outcome.stage1/llm replaced by the given JSON fragments.
func phasedWithStages(t *testing.T, status, stage1, llm string) *PhasedReviewReport {
	t.Helper()
	var doc map[string]any
	if err := json.Unmarshal(loadPhasedFixture(t, "phased_report_signals.json"), &doc); err != nil {
		t.Fatal(err)
	}
	doc["status"] = status
	o := doc["outcome"].(map[string]any)
	for k, frag := range map[string]string{"stage1": stage1, "llm": llm} {
		if frag == "" {
			continue
		}
		var v any
		if err := json.Unmarshal([]byte(frag), &v); err != nil {
			t.Fatal(err)
		}
		o[k] = v
	}
	b, err := json.Marshal(doc)
	if err != nil {
		t.Fatal(err)
	}
	return decodePhasedStrict(t, b)
}

func TestValidatePhasedStagesAccepts(t *testing.T) {
	for _, c := range []struct{ status, stage1, llm string }{
		{"partial", `{"state":"complete","files_scanned":2,"files_total":2,"findings":1}`, `{"state":"in_progress","reason":"llm_not_run"}`},
		{"partial", `{"state":"complete","files_scanned":2,"files_total":2,"findings":0}`, `{"state":"partial","reason":"tier_blocked"}`},
		{"partial", `{"state":"partial","files_scanned":1,"files_total":2,"findings":0}`, `{"state":"not_run"}`},
		{"partial", "", ""},
	} {
		if err := ValidatePhasedReviewReport(phasedWithStages(t, c.status, c.stage1, c.llm)); err != nil {
			t.Fatalf("%+v: %v", c, err)
		}
	}
}

func TestValidatePhasedStagesRefuses(t *testing.T) {
	for _, c := range []struct{ stage1, llm, want string }{
		{`{"state":"done","files_scanned":2,"files_total":2,"findings":1}`, `{"state":"partial"}`, "outcome.stage1.state"},
		{`{"state":"complete","files_scanned":3,"files_total":2,"findings":1}`, `{"state":"partial"}`, "outcome.stage1"},
		{`{"state":"complete","files_scanned":1,"files_total":2,"findings":1}`, `{"state":"partial"}`, "outcome.stage1"},
		{`{"state":"complete","files_scanned":2,"files_total":2,"findings":-1}`, `{"state":"partial"}`, "outcome.stage1"},
		{`{"state":"complete","files_scanned":2,"files_total":2,"findings":1}`, `{"state":"later"}`, "outcome.llm.state"},
		{`{"state":"complete","files_scanned":2,"files_total":2,"findings":1}`, `{"state":"partial","reason":"nope"}`, "outcome.llm.reason"},
		{`{"state":"complete","files_scanned":2,"files_total":2,"findings":1}`, "", "outcome.llm"},
		{"", `{"state":"partial"}`, "outcome.stage1"},
	} {
		err := ValidatePhasedReviewReport(phasedWithStages(t, "partial", c.stage1, c.llm))
		if err == nil || !strings.Contains(err.Error(), c.want) {
			t.Fatalf("%+v: want error with %q, got %v", c, c.want, err)
		}
	}
}
