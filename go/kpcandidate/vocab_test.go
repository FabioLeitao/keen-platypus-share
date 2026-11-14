package kpcandidate

import (
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestFromHarnessVerdict_map(t *testing.T) {
	cases := []struct {
		in   string
		want kpreceipt.CandidateState
		ok   bool
	}{
		{"REFUTED", kpreceipt.CandidateDismissed, true},
		{"refuted", kpreceipt.CandidateDismissed, true},
		{"  Refuted  ", kpreceipt.CandidateDismissed, true},
		{"UNVERIFIABLE", kpreceipt.CandidateInconclusive, true},
		{"unparseable", kpreceipt.CandidateInconclusive, true},
		{"CONFIRMED", kpreceipt.CandidateValidating, true},
		{"confirmed", kpreceipt.CandidateValidating, true},
		{"", "", false},
		{"MAYBE", "", false},
		{"UNKNOWN", "", false},
	}
	for _, tc := range cases {
		got, ok := FromHarnessVerdict(tc.in)
		if ok != tc.ok || got != tc.want {
			t.Fatalf("%q: got (%q, %v) want (%q, %v)", tc.in, got, ok, tc.want, tc.ok)
		}
	}
}
