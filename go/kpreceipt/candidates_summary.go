package kpreceipt

import "fmt"

// CandidatesSummary holds per-state counts for mission candidates (#239).
type CandidatesSummary struct {
	Suspected    int `json:"suspected"`
	Validating   int `json:"validating"`
	Confirmed    int `json:"confirmed"`
	Dismissed    int `json:"dismissed"`
	Inconclusive int `json:"inconclusive"`
}

// SummarizeCandidates counts findings by candidate_state.
func SummarizeCandidates(findings []Finding) CandidatesSummary {
	var s CandidatesSummary
	for _, f := range findings {
		switch f.CandidateState {
		case CandidateSuspected:
			s.Suspected++
		case CandidateValidating:
			s.Validating++
		case CandidateConfirmed:
			s.Confirmed++
		case CandidateDismissed:
			s.Dismissed++
		case CandidateInconclusive:
			s.Inconclusive++
		}
	}
	return s
}

func validateCandidatesSummary(receipt *RunReceipt) error {
	if receipt.CandidatesSummary == nil {
		return nil
	}
	want := SummarizeCandidates(receipt.Findings)
	got := *receipt.CandidatesSummary
	if got != want {
		return fmt.Errorf("candidates_summary does not match findings")
	}
	return nil
}
