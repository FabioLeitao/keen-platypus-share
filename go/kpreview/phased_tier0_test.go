package kpreview

import "testing"

// D5.28-13 (docs/desenho/5.28.md, contract 5): outcome.tier0 and signals[].tier0 of the phased report.

func TestValidatePhasedReportTier0(t *testing.T) {
	good := loadPhasedFixture(t, "phased_report_tier0.json")
	if err := ValidatePhasedReviewReport(decodePhasedStrict(t, good)); err != nil {
		t.Fatalf("testdata recusado: %v", err)
	}
	str := func(s string) *string { return &s }
	cases := []struct {
		name string
		edit func(r *PhasedReviewReport)
	}{
		{"cause com escalated", func(r *PhasedReviewReport) { r.Outcome.Tier0.State = "escalated" }},
		{"absent sem cause", func(r *PhasedReviewReport) {
			r.Outcome.Tier0.State = "absent"
			r.Outcome.Tier0.Cause = nil
		}},
		{"cause de outro estado", func(r *PhasedReviewReport) { r.Outcome.Tier0.State = "failed" }},
		{"resolved com status partial", func(r *PhasedReviewReport) {
			r.Outcome.Tier0.State = "resolved"
			r.Outcome.Tier0.Cause = nil
			r.Outcome.Tier0.Effect = "closed_without_llm"
		}},
		{"effect errado", func(r *PhasedReviewReport) { r.Outcome.Tier0.Effect = "closed_without_llm" }},
		{"state fora do enum", func(r *PhasedReviewReport) { r.Outcome.Tier0.State = "outro" }},
		{"tier0 num sinal llm", func(r *PhasedReviewReport) { r.Signals[0].Tier0 = str("unlicensed") }},
		{"tier0 do sinal diferente do outcome", func(r *PhasedReviewReport) {
			for i := range r.Signals {
				if r.Signals[i].Source == "scanner" {
					r.Signals[i].Tier0 = str("escalated")
				}
			}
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
	// tier0_only needs resolved, and resolved needs tier0_only
	r := decodePhasedStrict(t, good)
	r.Status = "tier0_only"
	if err := ValidatePhasedReviewReport(r); err == nil {
		t.Fatal("tier0_only com unlicensed aceito")
	}
}

func TestValidatePhasedReportTier0TestdataBeforeStillValid(t *testing.T) {
	for _, name := range []string{"phased_report_minimal.json", "phased_report_models.json",
		"phased_report_skipped_capped.json", "phased_report_signals.json"} {
		if err := ValidatePhasedReviewReport(decodePhasedStrict(t, loadPhasedFixture(t, name))); err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
}

func TestPhasedReportTier0SchemaParity(t *testing.T) {
	assertSameStrings(t, "tier0.state", schemaDefEnum(t, "tier0", "state"), enumStrings(AllPhasedTier0States()))
	assertSameStrings(t, "tier0.cause", schemaDefEnum(t, "tier0", "cause"), enumStrings(AllPhasedTier0Causes()))
	assertSameStrings(t, "tier0.effect", schemaDefEnum(t, "tier0", "effect"), enumStrings(AllPhasedTier0Effects()))
	assertSameStrings(t, "signal.tier0", schemaDefEnum(t, "signal", "tier0"), enumStrings(AllPhasedTier0States()))
}
