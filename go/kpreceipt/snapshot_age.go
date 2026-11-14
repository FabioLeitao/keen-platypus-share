package kpreceipt

import (
	"fmt"
	"time"
)

// SnapshotKind labels offline bundle entries reported on the receipt (#245).
type SnapshotKind string

const (
	SnapshotKindRules  SnapshotKind = "rules"
	SnapshotKindVulnDB SnapshotKind = "vulndb"
)

// SnapshotAge reports how old an offline rules pack or vulnerability DB was at run finish.
type SnapshotAge struct {
	Name       string       `json:"name"`
	Kind       SnapshotKind `json:"kind"`
	CapturedAt string       `json:"captured_at"`
	AgeSeconds int64        `json:"age_seconds"`
}

func validSnapshotKind(k SnapshotKind) bool {
	switch k {
	case SnapshotKindRules, SnapshotKindVulnDB:
		return true
	default:
		return false
	}
}

// SnapshotAgeFromCaptured builds one age row relative to finishedAt (RFC3339 UTC).
func SnapshotAgeFromCaptured(name string, kind SnapshotKind, capturedAtRFC3339, finishedAtRFC3339 string) (SnapshotAge, error) {
	captured, err := parseRFC3339UTC(capturedAtRFC3339)
	if err != nil {
		return SnapshotAge{}, fmt.Errorf("captured_at: %w", err)
	}
	finished, err := parseRFC3339UTC(finishedAtRFC3339)
	if err != nil {
		return SnapshotAge{}, fmt.Errorf("finished_at: %w", err)
	}
	if captured.After(finished) {
		return SnapshotAge{}, fmt.Errorf("captured_at must not be after run finish time")
	}
	age := finished.Sub(captured)
	if age < 0 {
		return SnapshotAge{}, fmt.Errorf("age_seconds must be >= 0")
	}
	sec := int64(age / time.Second)
	return SnapshotAge{
		Name:       name,
		Kind:       kind,
		CapturedAt: capturedAtRFC3339,
		AgeSeconds: sec,
	}, nil
}

func validateSnapshotAges(minor int, finishedAt time.Time, ages []SnapshotAge) error {
	if minor < 4 {
		if len(ages) > 0 {
			return fmt.Errorf("snapshot_ages requires schema_version >= 1.4")
		}
		return nil
	}
	for i, sa := range ages {
		if err := requireNonEmptyBounded(fmt.Sprintf("snapshot_ages[%d].name", i), sa.Name, MaxLenSnapshotName); err != nil {
			return err
		}
		if !validSnapshotKind(sa.Kind) {
			return fmt.Errorf("snapshot_ages[%d].kind %q is invalid", i, sa.Kind)
		}
		if err := validateRFC3339UTC(sa.CapturedAt); err != nil {
			return fmt.Errorf("snapshot_ages[%d].captured_at: %w", i, err)
		}
		captured, err := parseRFC3339UTC(sa.CapturedAt)
		if err != nil {
			return fmt.Errorf("snapshot_ages[%d].captured_at: %w", i, err)
		}
		if captured.After(finishedAt) {
			return fmt.Errorf("snapshot_ages[%d].captured_at must not be in the future relative to timings.finished_at", i)
		}
		if sa.AgeSeconds < 0 {
			return fmt.Errorf("snapshot_ages[%d].age_seconds must be >= 0", i)
		}
		want := int64(finishedAt.Sub(captured) / time.Second)
		if sa.AgeSeconds != want {
			return fmt.Errorf("snapshot_ages[%d].age_seconds must match finished_at - captured_at", i)
		}
	}
	return nil
}
