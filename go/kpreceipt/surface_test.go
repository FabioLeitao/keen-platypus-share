package kpreceipt

import "testing"

func TestValidateRunReceipt_surfaceRequires14(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.2"
	r.Surface = string(SurfacePeriodic)
	if err := ValidateRunReceipt(r); err == nil {
		t.Fatal("expected surface gate error")
	}
}

func TestValidateRunReceipt_surfacePeriodic14(t *testing.T) {
	r := minimalValidReceipt()
	r.SchemaVersion = "1.4"
	r.Surface = string(SurfacePeriodic)
	if err := ValidateRunReceipt(r); err != nil {
		t.Fatal(err)
	}
}

func minimalValidReceipt() *RunReceipt {
	return &RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            "a000000000000000000000000000000000000000",
		HeadSHA:            "b000000000000000000000000000000000000000",
		Scope:              "full",
		Tools:              []ToolRecord{{Name: "semgrep", Coverage: CoverageCompleted, Version: "1"}},
		Egress:             EgressRecord{State: EgressLocalOnly},
		InstructionsDigest: "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
		Timings: Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
}
