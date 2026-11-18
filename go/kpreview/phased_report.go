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

// PhasedSkipCode is the stable code of a file stage 2 did not review (keen-platypus#464).
type PhasedSkipCode string

const (
	PhasedSkipLockfile     PhasedSkipCode = "lockfile"
	PhasedSkipBinary       PhasedSkipCode = "binary"
	PhasedSkipMaxFileBytes PhasedSkipCode = "max_file_bytes"
	PhasedSkipMaxFiles     PhasedSkipCode = "max_files"
)

func AllPhasedSkipCodes() []PhasedSkipCode {
	return []PhasedSkipCode{PhasedSkipLockfile, PhasedSkipBinary, PhasedSkipMaxFileBytes, PhasedSkipMaxFiles}
}

// PhasedCapKind says which KP_REVIEW_PHASED_MAX_CLAIMS cut dropped a claim (keen-platypus#464).
type PhasedCapKind string

const (
	PhasedCapPerAnswer PhasedCapKind = "per_answer"
	PhasedCapTotal     PhasedCapKind = "total"
)

func AllPhasedCapKinds() []PhasedCapKind {
	return []PhasedCapKind{PhasedCapPerAnswer, PhasedCapTotal}
}

type PhasedReviewCounters struct {
	FilesReviewed int  `json:"files_reviewed"`
	Claims        int  `json:"claims"`
	Confirmed     int  `json:"confirmed"`
	Refuted       int  `json:"refuted"`
	Unverified    int  `json:"unverified"`
	SkippedByCap  int  `json:"skipped_by_cap"`
	FormatErrors  *int `json:"format_errors,omitempty"`
}

// PhasedSkippedFile is one file stage 2 left out, with the stdout reason and its stable code.
type PhasedSkippedFile struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
	Code   string `json:"code"`
}

// PhasedCappedClaim is one claim cut by the claim budget; Stage and SourceFile only for per_answer.
type PhasedCappedClaim struct {
	Severity   string `json:"severity"`
	File       string `json:"file"`
	Line       string `json:"line"`
	Claim      string `json:"claim"`
	Cap        string `json:"cap"`
	Stage      string `json:"stage,omitempty"`
	SourceFile string `json:"source_file,omitempty"`
}

// PhasedOpinionKind is what one per_claim row answered (keen-platypus#465).
type PhasedOpinionKind string

const (
	PhasedOpinionConfirmed    PhasedOpinionKind = "confirmed"
	PhasedOpinionRefuted      PhasedOpinionKind = "refuted"
	PhasedOpinionUnverifiable PhasedOpinionKind = "unverifiable"
	PhasedOpinionUnparseable  PhasedOpinionKind = "unparseable"
	PhasedOpinionCallFailed   PhasedOpinionKind = "call_failed"
)

func AllPhasedOpinionKinds() []PhasedOpinionKind {
	return []PhasedOpinionKind{PhasedOpinionConfirmed, PhasedOpinionRefuted, PhasedOpinionUnverifiable, PhasedOpinionUnparseable, PhasedOpinionCallFailed}
}

// PhasedUsageSource says where the tokens of one call came from.
type PhasedUsageSource string

const (
	PhasedUsageSessionEvents PhasedUsageSource = "session_events"
	PhasedUsageTransport     PhasedUsageSource = "transport"
	PhasedUsageNone          PhasedUsageSource = "none"
)

func AllPhasedUsageSources() []PhasedUsageSource {
	return []PhasedUsageSource{PhasedUsageSessionEvents, PhasedUsageTransport, PhasedUsageNone}
}

// PhasedModelSource says where models_responded came from: session > proxy > alias.
type PhasedModelSource string

const (
	PhasedModelSession PhasedModelSource = "session"
	PhasedModelProxy   PhasedModelSource = "proxy"
	PhasedModelAlias   PhasedModelSource = "alias"
)

func AllPhasedModelSources() []PhasedModelSource {
	return []PhasedModelSource{PhasedModelSession, PhasedModelProxy, PhasedModelAlias}
}

// PhasedProxyJoin is the outcome of the proxy-log join of one call.
type PhasedProxyJoin string

const (
	PhasedProxyNotConsulted PhasedProxyJoin = "not_consulted"
	PhasedProxyOff          PhasedProxyJoin = "off"
	PhasedProxyMatched      PhasedProxyJoin = "matched"
	PhasedProxyAmbiguous    PhasedProxyJoin = "ambiguous"
	PhasedProxyNoMatch      PhasedProxyJoin = "no_match"
	PhasedProxyUnavailable  PhasedProxyJoin = "unavailable"
)

func AllPhasedProxyJoins() []PhasedProxyJoin {
	return []PhasedProxyJoin{PhasedProxyNotConsulted, PhasedProxyOff, PhasedProxyMatched, PhasedProxyAmbiguous, PhasedProxyNoMatch, PhasedProxyUnavailable}
}

// PhasedReviewCall is one ladder call of the run (keen-platypus#386); the model and token fields
// are optional (keen-platypus#465).
type PhasedReviewCall struct {
	Label              string   `json:"label"`
	Secs               int      `json:"secs"`
	SkillLoaded        bool     `json:"skill_loaded"`
	Profile            *string  `json:"profile,omitempty"`
	SessionID          *string  `json:"session_id,omitempty"`
	ModelRequested     *string  `json:"model_requested,omitempty"`
	ModelsResponded    []string `json:"models_responded,omitempty"`
	ModelSource        *string  `json:"model_source,omitempty"`
	ModelAlias         *string  `json:"model_alias,omitempty"`
	ProxyJoin          *string  `json:"proxy_join,omitempty"`
	ProvidersResponded []string `json:"providers_responded,omitempty"`
	UsageSource        *string  `json:"usage_source,omitempty"`
	PromptTokens       *int     `json:"prompt_tokens,omitempty"`
	CompletionTokens   *int     `json:"completion_tokens,omitempty"`
	CachedTokens       *int     `json:"cached_tokens,omitempty"`
	TotalTokens        *int     `json:"total_tokens,omitempty"`
}

// PhasedOpinion is one answer to one claim, with the model and its source (keen-platypus#465).
type PhasedOpinion struct {
	Stage           string   `json:"stage"`
	Profile         string   `json:"profile"`
	ModelsResponded []string `json:"models_responded"`
	ModelSource     string   `json:"model_source"`
	ModelAlias      string   `json:"model_alias"`
	Kind            string   `json:"kind"`
	Note            string   `json:"note"`
}

type PhasedReviewClaim struct {
	ID         string          `json:"id"`
	Severity   string          `json:"severity"`
	File       string          `json:"file"`
	Line       string          `json:"line"`
	InDiff     bool            `json:"in_diff"`
	Verdict    string          `json:"verdict"`
	Claim      string          `json:"claim"`
	Evidence   string          `json:"evidence"`
	Refutation string          `json:"refutation"`
	Tier       string          `json:"tier"`
	Profile    string          `json:"profile"`
	Opinions   []PhasedOpinion `json:"opinions,omitempty"`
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
	SkippedFiles  []PhasedSkippedFile  `json:"skipped_files,omitempty"`
	CappedClaims  []PhasedCappedClaim  `json:"capped_claims,omitempty"`
	Claims        []PhasedReviewClaim  `json:"claims"`
	Calls         []PhasedReviewCall   `json:"calls,omitempty"`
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
	if err := validatePhasedSkippedAndCapped(r); err != nil {
		return err
	}
	return validatePhasedModels(r)
}

const phasedModelMax = 128

func phasedEnumIn[T ~string](s string, all []T) bool {
	for _, v := range all {
		if string(v) == s {
			return true
		}
	}
	return false
}

func phasedModelsOK(models []string) bool {
	for _, m := range models {
		if m == "" || len(m) > phasedModelMax {
			return false
		}
	}
	return true
}

func optEnum[T ~string](p *string, all []T) bool {
	return p == nil || phasedEnumIn(*p, all)
}

// validatePhasedModels checks the model and token fields of calls[] and claims[].opinions
// (keen-platypus#465). All of them are optional: an older report stays valid.
func validatePhasedModels(r *PhasedReviewReport) error {
	for i, c := range r.Calls {
		if !optEnum(c.UsageSource, AllPhasedUsageSources()) {
			return fmt.Errorf("calls[%d].usage_source: not allowed", i)
		}
		if !optEnum(c.ModelSource, AllPhasedModelSources()) {
			return fmt.Errorf("calls[%d].model_source: not allowed", i)
		}
		if !optEnum(c.ProxyJoin, AllPhasedProxyJoins()) {
			return fmt.Errorf("calls[%d].proxy_join: not allowed", i)
		}
		if !phasedModelsOK(c.ModelsResponded) || !phasedModelsOK(c.ProvidersResponded) {
			return fmt.Errorf("calls[%d]: model or provider empty or over %d bytes", i, phasedModelMax)
		}
		for _, n := range []*int{c.PromptTokens, c.CompletionTokens, c.CachedTokens, c.TotalTokens} {
			if n != nil && *n < 0 {
				return fmt.Errorf("calls[%d]: negative token count", i)
			}
		}
	}
	for i, c := range r.Claims {
		for j, o := range c.Opinions {
			if !phasedEnumIn(o.Kind, AllPhasedOpinionKinds()) {
				return fmt.Errorf("claims[%d].opinions[%d].kind: not allowed", i, j)
			}
			if !phasedEnumIn(o.ModelSource, AllPhasedModelSources()) {
				return fmt.Errorf("claims[%d].opinions[%d].model_source: not allowed", i, j)
			}
			if !phasedModelsOK(o.ModelsResponded) {
				return fmt.Errorf("claims[%d].opinions[%d]: model empty or over %d bytes", i, j, phasedModelMax)
			}
		}
	}
	return nil
}

// validatePhasedSkippedAndCapped checks skipped_files and capped_claims (keen-platypus#464).
// Neither field is required: a report written before them stays valid.
func validatePhasedSkippedAndCapped(r *PhasedReviewReport) error {
	for i, f := range r.SkippedFiles {
		if strings.TrimSpace(f.Path) == "" || strings.TrimSpace(f.Reason) == "" {
			return fmt.Errorf("skipped_files[%d]: path and reason required", i)
		}
		if !phasedSkipCodeAllowed(f.Code) {
			return fmt.Errorf("skipped_files[%d].code: not allowed", i)
		}
	}
	for i, c := range r.CappedClaims {
		if !phasedSeverityAllowed(c.Severity) {
			return fmt.Errorf("capped_claims[%d].severity: not allowed", i)
		}
		if !phasedCapKindAllowed(c.Cap) {
			return fmt.Errorf("capped_claims[%d].cap: not allowed", i)
		}
		if c.Cap == string(PhasedCapPerAnswer) && (strings.TrimSpace(c.Stage) == "" || strings.TrimSpace(c.SourceFile) == "") {
			return fmt.Errorf("capped_claims[%d]: per_answer needs stage and source_file", i)
		}
	}
	if r.CappedClaims != nil && r.Counters.SkippedByCap != len(r.CappedClaims) {
		return fmt.Errorf("counters.skipped_by_cap: must match capped_claims length")
	}
	if r.Counters.SkippedByCap < 0 {
		return fmt.Errorf("counters.skipped_by_cap: negative")
	}
	return nil
}

func phasedSkipCodeAllowed(s string) bool {
	for _, v := range AllPhasedSkipCodes() {
		if string(v) == s {
			return true
		}
	}
	return false
}

func phasedCapKindAllowed(s string) bool {
	for _, v := range AllPhasedCapKinds() {
		if string(v) == s {
			return true
		}
	}
	return false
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
