package kpbaseline

import (
	"fmt"
	"time"
)

// BeyondHorizonSuppression is a suppression entry that expires past the policy horizon.
type BeyondHorizonSuppression struct {
	Entry       SuppressionEntry
	DaysOverCap int
}

// SuppressionHorizonEnd is the latest allowed expires_at instant (inclusive) from now.
func SuppressionHorizonEnd(now time.Time, maxSuppressionDays int) time.Time {
	if maxSuppressionDays < 1 {
		maxSuppressionDays = DefaultMaxSuppressionDays
	}
	return now.UTC().Add(time.Duration(maxSuppressionDays) * 24 * time.Hour)
}

// SuppressionBeyondHorizon reports whether expiresAt is after the allowed horizon.
func SuppressionBeyondHorizon(expiresAt, now time.Time, maxSuppressionDays int) (bool, int) {
	horizon := SuppressionHorizonEnd(now, maxSuppressionDays)
	if !expiresAt.After(horizon) {
		return false, 0
	}
	return true, daysOverCap(expiresAt, horizon)
}

func daysOverCap(expiresAt, horizon time.Time) int {
	over := expiresAt.Sub(horizon)
	if over <= 0 {
		return 0
	}
	days := int(over / (24 * time.Hour))
	if over%(24*time.Hour) != 0 {
		days++
	}
	if days < 1 {
		return 1
	}
	return days
}

// AssertSuppressionsWritable rejects suppressions that classify would not apply (#271-C).
func AssertSuppressionsWritable(doc *SuppressionsFile, maxSuppressionDays int, clock Clock) error {
	if doc == nil {
		return nil
	}
	if clock == nil {
		return fmt.Errorf("clock is required")
	}
	now := clock.Now().UTC()
	for i, entry := range doc.Suppressions {
		expires, err := parseRFC3339UTC(entry.ExpiresAt)
		if err != nil {
			return fmt.Errorf("suppressions[%d].expires_at: %w", i, err)
		}
		if beyond, days := SuppressionBeyondHorizon(expires, now, maxSuppressionDays); beyond {
			return fmt.Errorf("suppressions[%d].expires_at exceeds max_suppression_days by %d day(s)", i, days)
		}
	}
	return nil
}
