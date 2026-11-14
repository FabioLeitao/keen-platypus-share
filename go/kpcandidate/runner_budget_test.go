package kpcandidate

import (
	"context"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type hangValidator struct{}

func (hangValidator) Kind() ValidatorKind { return ValidatorTargetedTest }
func (hangValidator) Tool() string        { return "hang" }
func (hangValidator) Validate(ctx context.Context, _ kpreceipt.Finding) (ValidateResult, error) {
	select {
	case <-ctx.Done():
		return ValidateResult{}, ctx.Err()
	case <-time.After(5 * time.Second):
		return ValidateResult{Decision: DecisionUndecided}, nil
	}
}

func TestRunner_budgetExhausted_leavesInconclusive(t *testing.T) {
	ctx, cancel := kpbudget.WithSecondsAt(context.Background(), 1, time.Now().Add(-time.Second))
	defer cancel()
	runner := &Runner{Validators: []CandidateValidator{hangValidator{}}}
	f := kpreceipt.Finding{
		RuleID:         "R",
		Tool:           "semgrep",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location:       kpreceipt.Location{Path: "a.go", StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
	}
	got, err := runner.ProcessFinding(ctx, f)
	if err != nil {
		t.Fatal(err)
	}
	if got.CandidateState != kpreceipt.CandidateInconclusive {
		t.Fatalf("state %q", got.CandidateState)
	}
}

const testHeadSHA = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
