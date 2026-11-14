package kpbaseline

import (
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func mustFingerprint(t *testing.T, f kpreceipt.Finding) string {
	t.Helper()
	fp, err := FingerprintFinding(f)
	if err != nil {
		t.Fatal(err)
	}
	return fp
}

func baselineWithFingerprints(fps ...string) *BaselineFile {
	entries := make([]BaselineEntry, len(fps))
	for i, fp := range fps {
		entries[i] = BaselineEntry{
			Fingerprint: fp,
			RuleID:      "rule",
			Tool:        "tool",
			Path:        "p",
		}
	}
	return &BaselineFile{
		SchemaVersion: "1.0",
		Mission:       missionCodeSecurity,
		UpdatedAt:     "2026-09-26T12:00:00Z",
		Findings:      entries,
	}
}

func suppressionsFor(fp string, expiresAt string) *SuppressionsFile {
	return &SuppressionsFile{
		SchemaVersion: "1.0",
		Suppressions: []SuppressionEntry{{
			Fingerprint: fp,
			Reason:      "documented",
			Owner:       "owner@example.com",
			ExpiresAt:   expiresAt,
		}},
	}
}

func countBaselineNew(c Classification) int {
	n := 0
	for _, cf := range c.Findings {
		if cf.BaselineStatus == BaselineStatusNew {
			n++
		}
	}
	return n
}

func TestSecondRunZeroNew(t *testing.T) {
	f1 := sampleFinding("pkg/a.go", 1)
	f2 := sampleFinding("pkg/b.go", 2)
	fp1 := mustFingerprint(t, f1)
	fp2 := mustFingerprint(t, f2)
	base := baselineWithFingerprints(fp1, fp2)
	clock := FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}
	input := []kpreceipt.Finding{f1, f2}

	c1, err := Classify(input, base, nil, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if countBaselineNew(c1) != 0 {
		t.Fatalf("first run: want 0 new, got %d", countBaselineNew(c1))
	}
	c2, err := Classify(input, base, nil, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if countBaselineNew(c2) != 0 {
		t.Fatalf("second run: want 0 new, got %d", countBaselineNew(c2))
	}
}

func TestClassifyOmitsFindingsAbsentFromTheRun(t *testing.T) {
	kept := sampleFinding("pkg/kept.go", 1)
	gone := sampleFinding("pkg/gone.go", 2)
	base := baselineWithFingerprints(mustFingerprint(t, kept), mustFingerprint(t, gone))
	clock := FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}

	c, err := Classify([]kpreceipt.Finding{kept}, base, nil, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Findings) != 1 {
		t.Fatalf("classify returns only findings in this run: %d", len(c.Findings))
	}
	if c.Findings[0].Finding.Location.Path != "pkg/kept.go" {
		t.Fatalf("path: %s", c.Findings[0].Finding.Location.Path)
	}
}

func TestNewFindingAppearsAsNew(t *testing.T) {
	f := sampleFinding("pkg/new.go", 5)
	fpKnown := mustFingerprint(t, sampleFinding("pkg/old.go", 1))
	base := baselineWithFingerprints(fpKnown)
	clock := FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}

	c, err := Classify([]kpreceipt.Finding{f}, base, nil, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Findings) != 1 {
		t.Fatalf("finding must remain visible: %d", len(c.Findings))
	}
	if c.Findings[0].BaselineStatus != BaselineStatusNew {
		t.Fatalf("baseline status: %q", c.Findings[0].BaselineStatus)
	}
	if countBaselineNew(c) != 1 {
		t.Fatal("expected one new finding")
	}
}

func TestExpiredSuppressionSurfaces(t *testing.T) {
	f := sampleFinding("pkg/sup.go", 3)
	fp := mustFingerprint(t, f)
	expired := "2026-01-01T00:00:00Z"
	clock := FixedClock{T: time.Date(2026, 6, 1, 0, 0, 0, 0, time.UTC)}
	sup := suppressionsFor(fp, expired)

	c, err := Classify([]kpreceipt.Finding{f}, nil, sup, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Findings) != 1 {
		t.Fatal("expired suppression must not hide the finding")
	}
	if c.Findings[0].SuppressionStatus != SuppressionStatusExpired {
		t.Fatalf("status: %q", c.Findings[0].SuppressionStatus)
	}
	if len(c.ExpiredSuppressions) != 1 || c.ExpiredSuppressions[0].Fingerprint != fp {
		t.Fatalf("expired suppression record: %+v", c.ExpiredSuppressions)
	}
}

func TestActiveSuppressionKeepsFindingVisibleWithStatus(t *testing.T) {
	f := sampleFinding("pkg/active.go", 7)
	fp := mustFingerprint(t, f)
	active := "2027-01-01T00:00:00Z"
	clock := FixedClock{T: time.Date(2026, 6, 1, 0, 0, 0, 0, time.UTC)}
	sup := suppressionsFor(fp, active)

	c, err := Classify([]kpreceipt.Finding{f}, nil, sup, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if len(c.Findings) != 1 {
		t.Fatal("active suppression must keep finding visible")
	}
	if c.Findings[0].SuppressionStatus != SuppressionStatusActive {
		t.Fatalf("status: %q", c.Findings[0].SuppressionStatus)
	}
	if len(c.ExpiredSuppressions) != 0 {
		t.Fatal("active suppression must not appear in expired list")
	}
}

func TestSuppressionDoesNotChangeCandidateState(t *testing.T) {
	f := sampleFinding("pkg/state.go", 1)
	f.CandidateState = kpreceipt.CandidateSuspected
	fp := mustFingerprint(t, f)
	sup := suppressionsFor(fp, "2027-06-01T00:00:00Z")
	clock := FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}

	c, err := Classify([]kpreceipt.Finding{f}, nil, sup, clock, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if c.Findings[0].Finding.CandidateState != kpreceipt.CandidateSuspected {
		t.Fatalf("candidate_state mutated: %q", c.Findings[0].Finding.CandidateState)
	}
}

func TestClassifyRequiresClock(t *testing.T) {
	_, err := Classify(nil, nil, nil, nil, ClassifyConfig{})
	if err == nil {
		t.Fatal("expected error for nil clock")
	}
}
