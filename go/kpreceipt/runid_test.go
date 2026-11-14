package kpreceipt

import "testing"

func TestDeriveRunID_stable(t *testing.T) {
	r := &RunReceipt{
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            "a000000000000000000000000000000000000000",
		HeadSHA:            "b000000000000000000000000000000000000000",
		Scope:              "full",
		InstructionsDigest: "c0000000000000000000000000000000000000000000000000000000000000000",
		Timings:            Timings{StartedAt: "2026-09-26T12:00:00Z"},
	}
	a := DeriveRunID(r)
	b := DeriveRunID(r)
	if a == "" || a != b {
		t.Fatalf("DeriveRunID unstable: %q %q", a, b)
	}
	if len(a) != 32 {
		t.Fatalf("run_id length %d", len(a))
	}
}
