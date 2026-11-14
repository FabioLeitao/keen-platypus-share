package kpbaseline

import (
	"strings"
	"testing"
	"time"
)

func TestAssertSuppressionsWritable_rejectsBeyondHorizon(t *testing.T) {
	now := time.Date(2026, 6, 1, 12, 0, 0, 0, time.UTC)
	horizon := SuppressionHorizonEnd(now, DefaultMaxSuppressionDays)
	doc := suppressionsFor("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", horizon.Add(24*time.Hour).Format("2006-01-02T15:04:05Z"))
	err := AssertSuppressionsWritable(doc, DefaultMaxSuppressionDays, FixedClock{T: now})
	if err == nil || !strings.Contains(err.Error(), "max_suppression_days") {
		t.Fatalf("err %v", err)
	}
}

func TestAssertSuppressionsWritable_allowsWithinHorizon(t *testing.T) {
	now := time.Date(2026, 6, 1, 12, 0, 0, 0, time.UTC)
	horizon := SuppressionHorizonEnd(now, DefaultMaxSuppressionDays)
	doc := suppressionsFor("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", horizon.Format("2006-01-02T15:04:05Z"))
	if err := AssertSuppressionsWritable(doc, DefaultMaxSuppressionDays, FixedClock{T: now}); err != nil {
		t.Fatal(err)
	}
}
