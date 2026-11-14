package kpcandidate

import (
	"context"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// SafeReproductionStub is the default safe-reproduction validator (#239): always inconclusive.
type SafeReproductionStub struct {
	ToolName string
}

func (s *SafeReproductionStub) Kind() ValidatorKind { return ValidatorSafeRepro }

func (s *SafeReproductionStub) Tool() string {
	if s.ToolName != "" {
		return s.ToolName
	}
	return "safe-repro"
}

func (s *SafeReproductionStub) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	return ValidateResult{
		Decision: DecisionInconclusive,
		Reason:   "safe reproduction disabled",
	}, nil
}
