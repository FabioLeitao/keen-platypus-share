package kpreview

import (
	"fmt"
	"regexp"
	"strings"
)

const PhasedReviewReportSchemaVersion = "1.0"

// PhasedReviewStatus values match schemas/kp-phased-review-report.v1.schema.json status enum.
type PhasedReviewStatus string

const (
	PhasedStatusOK                    PhasedReviewStatus = "ok"
	PhasedStatusPartial               PhasedReviewStatus = "partial"
	PhasedStatusFailed                PhasedReviewStatus = "failed"
	PhasedStatusExternalNotAuthorized PhasedReviewStatus = "external_not_authorized"
	PhasedStatusNothingReviewed       PhasedReviewStatus = "nothing_reviewed"
	PhasedStatusTier0Only             PhasedReviewStatus = "tier0_only"
	PhasedStatusError                 PhasedReviewStatus = "error"
)

func AllPhasedReviewStatuses() []PhasedReviewStatus {
	return []PhasedReviewStatus{
		PhasedStatusOK,
		PhasedStatusPartial,
		PhasedStatusFailed,
		PhasedStatusExternalNotAuthorized,
		PhasedStatusNothingReviewed,
		PhasedStatusTier0Only,
		PhasedStatusError,
	}
}

type PhasedClaimSeverity string

const (
	PhasedSeverityHigh   PhasedClaimSeverity = "HIGH"
	PhasedSeverityMedium PhasedClaimSeverity = "MEDIUM"
	PhasedSeverityLow    PhasedClaimSeverity = "LOW"
)

func AllPhasedClaimSeverities() []PhasedClaimSeverity {
	return []PhasedClaimSeverity{PhasedSeverityHigh, PhasedSeverityMedium, PhasedSeverityLow}
}

type PhasedClaimVerdict string

const (
	PhasedVerdictConfirmed  PhasedClaimVerdict = "confirmed"
	PhasedVerdictRefuted    PhasedClaimVerdict = "refuted"
	PhasedVerdictUnverified PhasedClaimVerdict = "unverified"
)

func AllPhasedClaimVerdicts() []PhasedClaimVerdict {
	return []PhasedClaimVerdict{PhasedVerdictConfirmed, PhasedVerdictRefuted, PhasedVerdictUnverified}
}

type PhasedReviewCounters struct {
	FilesReviewed int `json:"files_reviewed"`
	Claims        int `json:"claims"`
	Confirmed     int `json:"confirmed"`
	Refuted       int `json:"refuted"`
	Unverified    int `json:"unverified"`
	SkippedByCap  int `json:"skipped_by_cap"`
}

type PhasedReviewClaim struct {
	ID         string `json:"id"`
	Severity   string `json:"severity"`
	File       string `json:"file"`
	Line       string `json:"line"`
	InDiff     bool   `json:"in_diff"`
	Verdict    string `json:"verdict"`
	Claim      string `json:"claim"`
	Evidence   string `json:"evidence"`
	Refutation string `json:"refutation"`
	Tier       string `json:"tier"`
	Profile    string `json:"profile"`
}

type PhasedIsolatedFile struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
}

type PhasedReviewReport struct {
	SchemaVersion string               `json:"schema_version"`
	PassID        string               `json:"pass_id"`
	Repo          string               `json:"repo"`
	PR            *string              `json:"pr"`
	BaseRef       *string              `json:"base_ref"`
	HeadSHA       string               `json:"head_sha"`
	Status        string               `json:"status"`
	Counters      PhasedReviewCounters `json:"counters"`
	TiersUsed     []string             `json:"tiers_used"`
	IsolatedFiles []PhasedIsolatedFile `json:"isolated_files,omitempty"`
	Claims        []PhasedReviewClaim  `json:"claims"`
}

var phasedHeadSHAPattern = regexp.MustCompile(`^[0-9a-f]{40}$`)

func ValidatePhasedReviewReport(r *PhasedReviewReport) error {
	if r == nil {
		return fmt.Errorf("nil report")
	}
	if r.SchemaVersion != PhasedReviewReportSchemaVersion {
		return fmt.Errorf("schema_version: want %q", PhasedReviewReportSchemaVersion)
	}
	if strings.TrimSpace(r.PassID) == "" {
		return fmt.Errorf("pass_id: required")
	}
	if len(strings.TrimSpace(r.Repo)) < 3 {
		return fmt.Errorf("repo: too short")
	}
	if !phasedHeadSHAPattern.MatchString(r.HeadSHA) {
		return fmt.Errorf("head_sha: invalid")
	}
	if !phasedStatusAllowed(r.Status) {
		return fmt.Errorf("status: %q not allowed", r.Status)
	}
	if r.Counters.Claims < 0 || r.Counters.Claims != len(r.Claims) {
		return fmt.Errorf("counters.claims: must match claims length")
	}
	for i, c := range r.Claims {
		if strings.TrimSpace(c.ID) == "" {
			return fmt.Errorf("claims[%d].id: required", i)
		}
		if !phasedSeverityAllowed(c.Severity) {
			return fmt.Errorf("claims[%d].severity: %q not allowed", i, c.Severity)
		}
		if !phasedVerdictAllowed(c.Verdict) {
			return fmt.Errorf("claims[%d].verdict: %q not allowed", i, c.Verdict)
		}
	}
	return nil
}

func phasedStatusAllowed(s string) bool {
	for _, v := range AllPhasedReviewStatuses() {
		if string(v) == s {
			return true
		}
	}
	return false
}

func phasedSeverityAllowed(s string) bool {
	for _, v := range AllPhasedClaimSeverities() {
		if string(v) == s {
			return true
		}
	}
	return false
}

func phasedVerdictAllowed(s string) bool {
	for _, v := range AllPhasedClaimVerdicts() {
		if string(v) == s {
			return true
		}
	}
	return false
}
