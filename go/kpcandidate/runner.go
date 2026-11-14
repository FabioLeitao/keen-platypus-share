package kpcandidate

import (
	"context"
	"fmt"
	"sync"

	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// Runner executes validators for mission candidates (#239).
type Runner struct {
	Validators []CandidateValidator
}

// ProcessFinding walks one suspected finding through validating to a terminal state.
func (r *Runner) ProcessFinding(ctx context.Context, f kpreceipt.Finding) (kpreceipt.Finding, error) {
	if f.CandidateState != kpreceipt.CandidateSuspected {
		return f, nil
	}
	if err := ctx.Err(); err != nil {
		if err := Transition(kpreceipt.CandidateSuspected, kpreceipt.CandidateValidating, ""); err != nil {
			return f, err
		}
		f.CandidateState = kpreceipt.CandidateValidating
		return r.inconclusiveForBudget(f, kpreceipt.CandidateValidating)
	}
	if err := Transition(kpreceipt.CandidateSuspected, kpreceipt.CandidateValidating, ""); err != nil {
		return f, err
	}
	f.CandidateState = kpreceipt.CandidateValidating
	state := kpreceipt.CandidateValidating
	budget := NewAttemptBudget()

	for _, v := range r.Validators {
		if err := ctx.Err(); err != nil {
			return r.inconclusiveForBudget(f, state)
		}
		for {
			if err := budget.RecordAttempt(v.Tool()); err != nil {
				break
			}
			if err := ctx.Err(); err != nil {
				return r.inconclusiveForBudget(f, state)
			}
			res, err := v.Validate(ctx, f)
			if err != nil {
				if ctx.Err() != nil {
					return r.inconclusiveForBudget(f, state)
				}
				break
			}
			switch res.Decision {
			case DecisionUndecided:
				continue
			case DecisionDismissed:
				if err := Transition(state, kpreceipt.CandidateDismissed, res.Reason); err != nil {
					return f, err
				}
				f.CandidateState = kpreceipt.CandidateDismissed
				f.CandidateReason = recordedCandidateReason(res.Reason)
				return f, nil
			case DecisionConfirmed:
				if res.Confirmation.Source != kpreceipt.ConfirmationDeterministic {
					return f, fmt.Errorf("validator %s: confirmed requires deterministic confirmation source", v.Kind())
				}
				if err := Transition(state, kpreceipt.CandidateConfirmed, res.Reason); err != nil {
					return f, err
				}
				f.CandidateState = kpreceipt.CandidateConfirmed
				f.Confirmations = append(f.Confirmations, res.Confirmation)
				return f, nil
			case DecisionInconclusive:
				if err := Transition(state, kpreceipt.CandidateInconclusive, res.Reason); err != nil {
					return f, err
				}
				f.CandidateState = kpreceipt.CandidateInconclusive
				f.CandidateReason = recordedCandidateReason(res.Reason)
				return f, nil
			default:
				break
			}
		}
	}
	reason := "no validator produced a decisive outcome"
	if err := Transition(state, kpreceipt.CandidateInconclusive, reason); err != nil {
		return f, err
	}
	f.CandidateState = kpreceipt.CandidateInconclusive
	f.CandidateReason = recordedCandidateReason(reason)
	return f, nil
}

// ProcessAll runs ProcessFinding per finding in parallel; candidates do not block each other.
func (r *Runner) ProcessAll(ctx context.Context, findings []kpreceipt.Finding) ([]kpreceipt.Finding, error) {
	if len(findings) == 0 {
		return findings, nil
	}
	out := make([]kpreceipt.Finding, len(findings))
	errs := make([]error, len(findings))
	var wg sync.WaitGroup
	wg.Add(len(findings))
	for i, f := range findings {
		go func(idx int, finding kpreceipt.Finding) {
			defer wg.Done()
			processed, err := r.ProcessFinding(ctx, finding)
			out[idx] = processed
			errs[idx] = err
		}(i, f)
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			return nil, fmt.Errorf("finding[%d]: %w", i, err)
		}
	}
	return out, nil
}

// DefaultValidatorOrder is the canonical validator chain (safe repro last).
func DefaultValidatorOrder(root string) []CandidateValidator {
	return []CandidateValidator{
		&LineContextDismiss{Root: root},
		&SafeReproductionStub{},
	}
}

func (r *Runner) inconclusiveForBudget(f kpreceipt.Finding, state kpreceipt.CandidateState) (kpreceipt.Finding, error) {
	reason := kpbudget.ExhaustedReason
	if err := Transition(state, kpreceipt.CandidateInconclusive, reason); err != nil {
		return f, err
	}
	f.CandidateState = kpreceipt.CandidateInconclusive
	f.CandidateReason = recordedCandidateReason(reason)
	return f, nil
}

func recordedCandidateReason(reason string) string {
	out := kpreceipt.SanitizeIdentifierField(reason)
	if out == "" {
		return "candidate transition recorded no reason"
	}
	return out
}
