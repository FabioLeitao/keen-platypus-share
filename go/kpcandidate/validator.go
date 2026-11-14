package kpcandidate

import (
	"context"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// ValidatorKind identifies a deterministic validation strategy (#239).
type ValidatorKind string

const (
	ValidatorRuleRecheck   ValidatorKind = "rule_recheck"
	ValidatorTargetedTest  ValidatorKind = "targeted_test"
	ValidatorCallSiteCheck ValidatorKind = "call_site_check"
	ValidatorSafeRepro     ValidatorKind = "safe_repro"
)

// Decision is the outcome of one validator invocation.
type Decision int

const (
	DecisionUndecided    Decision = 0
	DecisionDismissed    Decision = 1
	DecisionConfirmed    Decision = 2
	DecisionInconclusive Decision = 3
)

// ValidateResult is returned by CandidateValidator.Validate.
type ValidateResult struct {
	Decision     Decision
	Reason       string
	Confirmation kpreceipt.Confirmation
}

// CandidateValidator runs one prescribed check against a candidate finding.
type CandidateValidator interface {
	Kind() ValidatorKind
	Tool() string
	Validate(ctx context.Context, f kpreceipt.Finding) (ValidateResult, error)
}
