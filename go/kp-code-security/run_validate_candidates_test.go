package kpcodesecurity

import (
	"context"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpcandidate"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type stubDismissValidator struct{}

func (stubDismissValidator) Kind() kpcandidate.ValidatorKind { return kpcandidate.ValidatorRuleRecheck }
func (stubDismissValidator) Tool() string                    { return "rule-check" }
func (stubDismissValidator) Validate(context.Context, kpreceipt.Finding) (kpcandidate.ValidateResult, error) {
	return kpcandidate.ValidateResult{Decision: kpcandidate.DecisionDismissed, Reason: "refuted"}, nil
}

type stubUndecidedValidator struct{}

func (stubUndecidedValidator) Kind() kpcandidate.ValidatorKind {
	return kpcandidate.ValidatorTargetedTest
}
func (stubUndecidedValidator) Tool() string { return "targeted-test" }
func (stubUndecidedValidator) Validate(context.Context, kpreceipt.Finding) (kpcandidate.ValidateResult, error) {
	return kpcandidate.ValidateResult{Decision: kpcandidate.DecisionUndecided}, nil
}

type stubConfirmValidator struct{}

func (stubConfirmValidator) Kind() kpcandidate.ValidatorKind {
	return kpcandidate.ValidatorCallSiteCheck
}
func (stubConfirmValidator) Tool() string { return "call-site" }
func (stubConfirmValidator) Validate(context.Context, kpreceipt.Finding) (kpcandidate.ValidateResult, error) {
	return kpcandidate.ValidateResult{
		Decision: kpcandidate.DecisionConfirmed,
		Reason:   "proved",
		Confirmation: kpreceipt.Confirmation{
			Source:   kpreceipt.ConfirmationDeterministic,
			Tool:     "call-site",
			Evidence: "fixture",
		},
	}, nil
}

func TestRun_withoutValidateCandidates_leavesSuspected(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: defaultTestPolicy(),
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Receipt.Findings) != 1 || res.Receipt.Findings[0].CandidateState != kpreceipt.CandidateSuspected {
		t.Fatalf("finding %+v", res.Receipt.Findings)
	}
}

func TestRun_validateCandidates_dismissesFinding(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	deps := stubDeps(t, false)
	deps.CandidateValidators = []kpcandidate.CandidateValidator{stubDismissValidator{}}
	res, err := Run(context.Background(), RunOptions{
		Root:               root,
		OutDir:             out,
		Policy:             defaultTestPolicy(),
		ValidateCandidates: true,
		Deps:               deps,
	})
	if err != nil {
		t.Fatal(err)
	}
	f := res.Receipt.Findings[0]
	if f.CandidateState != kpreceipt.CandidateDismissed {
		t.Fatalf("state %q", f.CandidateState)
	}
	if res.Receipt.SchemaVersion != "1.9" {
		t.Fatalf("schema %q", res.Receipt.SchemaVersion)
	}
	if f.CandidateReason != "refuted" {
		t.Fatalf("reason %q", f.CandidateReason)
	}
	if res.Receipt.CandidatesSummary == nil || res.Receipt.CandidatesSummary.Dismissed != 1 {
		t.Fatalf("summary %+v", res.Receipt.CandidatesSummary)
	}
	if ExitCode(res.Receipt, res.Policy) != ExitOK {
		t.Fatal("advisory dismissed should exit 0")
	}
}

func TestRun_validateCandidates_inconclusiveWhenUndecided(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	deps := stubDeps(t, false)
	deps.CandidateValidators = []kpcandidate.CandidateValidator{stubUndecidedValidator{}}
	res, err := Run(context.Background(), RunOptions{
		Root:               root,
		OutDir:             out,
		Policy:             defaultTestPolicy(),
		ValidateCandidates: true,
		Deps:               deps,
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Receipt.Findings[0].CandidateState != kpreceipt.CandidateInconclusive {
		t.Fatalf("state %q", res.Receipt.Findings[0].CandidateState)
	}
	if res.Receipt.CandidatesSummary == nil || res.Receipt.CandidatesSummary.Inconclusive != 1 {
		t.Fatalf("summary %+v", res.Receipt.CandidatesSummary)
	}
}

func TestRun_validateCandidates_confirmedWithDeterministicConfirmation(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	deps := stubDeps(t, false)
	deps.CandidateValidators = []kpcandidate.CandidateValidator{stubConfirmValidator{}}
	res, err := Run(context.Background(), RunOptions{
		Root:               root,
		OutDir:             out,
		Policy:             defaultTestPolicy(),
		ValidateCandidates: true,
		Deps:               deps,
	})
	if err != nil {
		t.Fatal(err)
	}
	f := res.Receipt.Findings[0]
	if f.CandidateState != kpreceipt.CandidateConfirmed {
		t.Fatalf("state %q", f.CandidateState)
	}
	if len(f.Confirmations) != 1 {
		t.Fatalf("confirmations %+v", f.Confirmations)
	}
}

func defaultTestPolicy() kppolicy.Policy {
	return kppolicy.Default()
}
