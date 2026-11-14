package kpcandidate

import (
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// FromHarnessVerdict maps phased harness verdict tokens to mission candidate states (#239, ADR-0015).
// A harness CONFIRMED is judgment only — it maps to validating, never mission confirmed.
func FromHarnessVerdict(v string) (kpreceipt.CandidateState, bool) {
	switch strings.TrimSpace(strings.ToUpper(v)) {
	case "REFUTED":
		return kpreceipt.CandidateDismissed, true
	case "UNVERIFIABLE", "UNPARSEABLE":
		return kpreceipt.CandidateInconclusive, true
	case "CONFIRMED":
		return kpreceipt.CandidateValidating, true
	default:
		return "", false
	}
}
