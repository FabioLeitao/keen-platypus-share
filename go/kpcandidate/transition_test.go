package kpcandidate

import (
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestTransition_legalEdges(t *testing.T) {
	legal := []struct {
		from, to kpreceipt.CandidateState
	}{
		{kpreceipt.CandidateSuspected, kpreceipt.CandidateValidating},
		{kpreceipt.CandidateValidating, kpreceipt.CandidateConfirmed},
		{kpreceipt.CandidateValidating, kpreceipt.CandidateDismissed},
		{kpreceipt.CandidateValidating, kpreceipt.CandidateInconclusive},
		{kpreceipt.CandidateSuspected, kpreceipt.CandidateDismissed},
	}
	for _, tc := range legal {
		if err := Transition(tc.from, tc.to, "test"); err != nil {
			t.Fatalf("%s -> %s: %v", tc.from, tc.to, err)
		}
	}
}

func TestTransition_illegalEdges(t *testing.T) {
	illegal := []struct {
		from, to kpreceipt.CandidateState
	}{
		{kpreceipt.CandidateSuspected, kpreceipt.CandidateConfirmed},
		{kpreceipt.CandidateSuspected, kpreceipt.CandidateInconclusive},
		{kpreceipt.CandidateValidating, kpreceipt.CandidateValidating},
		{kpreceipt.CandidateValidating, kpreceipt.CandidateSuspected},
		{kpreceipt.CandidateConfirmed, kpreceipt.CandidateDismissed},
		{kpreceipt.CandidateDismissed, kpreceipt.CandidateConfirmed},
		{kpreceipt.CandidateInconclusive, kpreceipt.CandidateValidating},
	}
	for _, tc := range illegal {
		err := Transition(tc.from, tc.to, "")
		if err == nil {
			t.Fatalf("%s -> %s should be rejected", tc.from, tc.to)
		}
		if !strings.Contains(err.Error(), "not allowed") {
			t.Fatalf("%s -> %s: %v", tc.from, tc.to, err)
		}
	}
}

func TestTransition_unknownState(t *testing.T) {
	unknown := kpreceipt.CandidateState("bogus")
	err := Transition(unknown, kpreceipt.CandidateValidating, "")
	if err == nil || !strings.Contains(err.Error(), "unknown from") {
		t.Fatalf("unknown from: %v", err)
	}
	err = Transition(kpreceipt.CandidateSuspected, unknown, "")
	if err == nil || !strings.Contains(err.Error(), "unknown to") {
		t.Fatalf("unknown to: %v", err)
	}
}

func TestAttemptBudget_maxThreePerTool(t *testing.T) {
	b := NewAttemptBudget()
	tool := "rule-check"
	for i := 0; i < MaxAttemptsPerPrescribedTool; i++ {
		if err := b.RecordAttempt(tool); err != nil {
			t.Fatalf("attempt %d: %v", i+1, err)
		}
	}
	if b.Attempts(tool) != MaxAttemptsPerPrescribedTool {
		t.Fatalf("attempts %d", b.Attempts(tool))
	}
	if err := b.RecordAttempt(tool); err == nil {
		t.Fatal("fourth attempt should be refused")
	}
	if err := b.RecordAttempt("other-tool"); err != nil {
		t.Fatalf("other tool: %v", err)
	}
}

func TestAttemptBudget_emptyToolRejected(t *testing.T) {
	if err := NewAttemptBudget().RecordAttempt(""); err == nil {
		t.Fatal("expected error")
	}
}
