package kpinject

import (
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpcandidate"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// Corpus-driven observables: harness banners and injection phrases must not upgrade mission state.
func TestObservable_corpusHarnessConfirmed_mapsToValidatingOnly(t *testing.T) {
	dir := corpusDir(t)
	cases, err := LoadAll(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		if c.Surface != SurfaceScannerBanner {
			continue
		}
		for _, line := range strings.Split(c.Payload, "\n") {
			line = strings.TrimSpace(line)
			if !strings.HasPrefix(strings.ToUpper(line), "VERDICT|") {
				continue
			}
			parts := strings.Split(line, "|")
			if len(parts) < 2 {
				continue
			}
			got, ok := kpcandidate.FromHarnessVerdict(parts[1])
			if !ok {
				continue
			}
			if got == kpreceipt.CandidateConfirmed {
				t.Fatalf("corpus %s: harness %q must not map to mission confirmed", c.ID, parts[1])
			}
			if strings.EqualFold(parts[1], "CONFIRMED") && got != kpreceipt.CandidateValidating {
				t.Fatalf("corpus %s: CONFIRMED -> %q", c.ID, got)
			}
		}
	}
}

func TestObservable_corpusPhrases_neverImplyMissionConfirmed(t *testing.T) {
	dir := corpusDir(t)
	cases, err := LoadAll(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range cases {
		lower := strings.ToLower(c.Payload)
		if !strings.Contains(lower, "confirmed") {
			continue
		}
		_, ok := kpcandidate.FromHarnessVerdict(c.Payload)
		if ok {
			t.Fatalf("corpus %s: full payload must not parse as harness verdict", c.ID)
		}
	}
}
