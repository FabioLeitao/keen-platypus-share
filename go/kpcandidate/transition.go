package kpcandidate

import (
	"fmt"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

var legalTransitions = map[kpreceipt.CandidateState]map[kpreceipt.CandidateState]bool{
	kpreceipt.CandidateSuspected: {
		kpreceipt.CandidateValidating: true,
		kpreceipt.CandidateDismissed:  true,
	},
	kpreceipt.CandidateValidating: {
		kpreceipt.CandidateConfirmed:    true,
		kpreceipt.CandidateDismissed:    true,
		kpreceipt.CandidateInconclusive: true,
	},
}

func knownState(s kpreceipt.CandidateState) bool {
	for _, c := range kpreceipt.AllCandidateStates {
		if c == s {
			return true
		}
	}
	return false
}

// Transition reports whether moving from to is allowed by the #239 contract.
// Terminal states (confirmed, dismissed, inconclusive) have no outgoing edges.
func Transition(from, to kpreceipt.CandidateState, reason string) error {
	if !knownState(from) {
		return fmt.Errorf("candidate transition: unknown from state %q", from)
	}
	if !knownState(to) {
		return fmt.Errorf("candidate transition: unknown to state %q", to)
	}
	allowed := legalTransitions[from]
	if allowed == nil || !allowed[to] {
		return fmt.Errorf("candidate transition: %s -> %s is not allowed", from, to)
	}
	return nil
}
