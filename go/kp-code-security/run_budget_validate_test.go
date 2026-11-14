package kpcodesecurity

import (
	"context"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpcandidate"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type hangValidator struct{}

func (hangValidator) Kind() kpcandidate.ValidatorKind { return kpcandidate.ValidatorTargetedTest }
func (hangValidator) Tool() string                    { return "hang" }
func (hangValidator) Validate(ctx context.Context, _ kpreceipt.Finding) (kpcandidate.ValidateResult, error) {
	select {
	case <-ctx.Done():
		return kpcandidate.ValidateResult{}, ctx.Err()
	case <-time.After(5 * time.Second):
		return kpcandidate.ValidateResult{Decision: kpcandidate.DecisionUndecided}, nil
	}
}

func TestApplyCandidateValidation_budgetExhausted_inconclusive(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.4",
		Findings: []kpreceipt.Finding{{
			RuleID:         "TEST.RULE",
			Tool:           "semgrep",
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location: kpreceipt.Location{
				Path:        "main.go",
				StartLine:   1,
				EndLine:     1,
				SnapshotSHA: testHeadSHA,
			},
		}},
	}
	ctx, cancel := kpbudget.WithSecondsAt(context.Background(), 1, time.Now().Add(-time.Second))
	defer cancel()
	if err := applyCandidateValidation(ctx, receipt, []kpcandidate.CandidateValidator{hangValidator{}}, ""); err != nil {
		t.Fatal(err)
	}
	if receipt.Findings[0].CandidateState != kpreceipt.CandidateInconclusive {
		t.Fatalf("state %q", receipt.Findings[0].CandidateState)
	}
}
