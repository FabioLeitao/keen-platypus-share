package kpbaseline

import (
	"fmt"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// BaselineStatus is whether a finding fingerprint is already in the triaged baseline file.
type BaselineStatus string

const (
	BaselineStatusNew      BaselineStatus = "new"
	BaselineStatusExisting BaselineStatus = "existing"
)

// SuppressionStatus is the alert-fatigue overlay for a finding (distinct from candidate_state).
type SuppressionStatus string

const (
	SuppressionStatusNone    SuppressionStatus = "none"
	SuppressionStatusActive  SuppressionStatus = "suppressed"
	SuppressionStatusExpired SuppressionStatus = "expired_suppression"
)

// ClassifiedFinding is one run finding with baseline and suppression classification.
type ClassifiedFinding struct {
	Finding           kpreceipt.Finding
	Fingerprint       string
	BaselineStatus    BaselineStatus
	SuppressionStatus SuppressionStatus
}

// Classification is the output of Classify. Every input finding remains in Findings.
type Classification struct {
	Findings                  []ClassifiedFinding
	ExpiredSuppressions       []SuppressionEntry
	BeyondHorizonSuppressions []BeyondHorizonSuppression
}

// ClassifyConfig tunes suppression horizon behavior (#271-C).
type ClassifyConfig struct {
	MaxSuppressionDays int // when < 1, DefaultMaxSuppressionDays is used
}

func (cfg ClassifyConfig) maxDays() int {
	if cfg.MaxSuppressionDays < MinMaxSuppressionDays {
		return DefaultMaxSuppressionDays
	}
	return cfg.MaxSuppressionDays
}

// Classify labels findings as new or existing against the baseline and applies suppressions
// using clock for expiry. Expired suppressions do not hide findings; they are listed separately.
func Classify(findings []kpreceipt.Finding, baseline *BaselineFile, suppressions *SuppressionsFile, clock Clock, cfg ClassifyConfig) (Classification, error) {
	if clock == nil {
		return Classification{}, fmt.Errorf("clock is required")
	}
	now := clock.Now().UTC()
	maxDays := cfg.maxDays()
	baseSet := baselineFingerprintSet(baseline)
	supMap := suppressionByFingerprint(suppressions)
	beyondSeen := make(map[string]struct{})

	out := Classification{}
	for i, f := range findings {
		fp, err := FingerprintFinding(f)
		if err != nil {
			return Classification{}, fmt.Errorf("findings[%d]: %w", i, err)
		}
		cf := ClassifiedFinding{
			Finding:     f,
			Fingerprint: fp,
		}
		if baseSet[fp] {
			cf.BaselineStatus = BaselineStatusExisting
		} else {
			cf.BaselineStatus = BaselineStatusNew
		}
		if ent, ok := supMap[fp]; ok {
			expires, err := parseRFC3339UTC(ent.ExpiresAt)
			if err != nil {
				return Classification{}, fmt.Errorf("suppressions entry for %s: %w", fp, err)
			}
			if beyond, daysOver := SuppressionBeyondHorizon(expires, now, maxDays); beyond {
				cf.SuppressionStatus = SuppressionStatusNone
				if _, dup := beyondSeen[fp]; !dup {
					beyondSeen[fp] = struct{}{}
					out.BeyondHorizonSuppressions = append(out.BeyondHorizonSuppressions, BeyondHorizonSuppression{
						Entry:       ent,
						DaysOverCap: daysOver,
					})
				}
			} else if now.Before(expires) {
				cf.SuppressionStatus = SuppressionStatusActive
			} else {
				cf.SuppressionStatus = SuppressionStatusExpired
				out.ExpiredSuppressions = append(out.ExpiredSuppressions, ent)
			}
		} else {
			cf.SuppressionStatus = SuppressionStatusNone
		}
		out.Findings = append(out.Findings, cf)
	}
	return out, nil
}

func baselineFingerprintSet(b *BaselineFile) map[string]bool {
	set := make(map[string]bool)
	if b == nil {
		return set
	}
	for _, e := range b.Findings {
		set[e.Fingerprint] = true
	}
	return set
}

func suppressionByFingerprint(s *SuppressionsFile) map[string]SuppressionEntry {
	m := make(map[string]SuppressionEntry)
	if s == nil {
		return m
	}
	for _, e := range s.Suppressions {
		m[e.Fingerprint] = e
	}
	return m
}
