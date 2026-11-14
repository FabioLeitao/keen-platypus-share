package kpbaseline

import (
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestClassify_suppressionHorizon_table(t *testing.T) {
	now := time.Date(2026, 6, 1, 12, 0, 0, 0, time.UTC)
	clock := FixedClock{T: now}
	maxDays := 365
	horizon := SuppressionHorizonEnd(now, maxDays)
	cases := []struct {
		name       string
		expires    string
		wantSup    SuppressionStatus
		wantBeyond bool
	}{
		{
			name:    "exactly_at_cap_applies",
			expires: horizon.Format("2006-01-02T15:04:05Z"),
			wantSup: SuppressionStatusActive,
		},
		{
			name:       "one_second_over_not_applied",
			expires:    horizon.Add(time.Second).Format("2006-01-02T15:04:05Z"),
			wantSup:    SuppressionStatusNone,
			wantBeyond: true,
		},
		{
			name:    "expired_stays_expired",
			expires: "2026-01-01T00:00:00Z",
			wantSup: SuppressionStatusExpired,
		},
		{
			name:       "year_9999_never_applies",
			expires:    "9999-12-31T23:59:59Z",
			wantSup:    SuppressionStatusNone,
			wantBeyond: true,
		},
	}
	for _, tc := range cases {
		f := sampleFinding("pkg/h.go", 1)
		gotFP := mustFingerprint(t, f)
		sup := suppressionsFor(gotFP, tc.expires)
		c, err := Classify([]kpreceipt.Finding{f}, nil, sup, clock, ClassifyConfig{MaxSuppressionDays: maxDays})
		if err != nil {
			t.Fatalf("%s: %v", tc.name, err)
		}
		if c.Findings[0].SuppressionStatus != tc.wantSup {
			t.Fatalf("%s: status %q", tc.name, c.Findings[0].SuppressionStatus)
		}
		if tc.wantBeyond && len(c.BeyondHorizonSuppressions) != 1 {
			t.Fatalf("%s: beyond %+v", tc.name, c.BeyondHorizonSuppressions)
		}
		if !tc.wantBeyond && len(c.BeyondHorizonSuppressions) != 0 {
			t.Fatalf("%s: unexpected beyond %+v", tc.name, c.BeyondHorizonSuppressions)
		}
	}
}
