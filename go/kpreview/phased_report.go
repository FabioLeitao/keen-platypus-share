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
	// keen-platypus#533: the syntax claims the KP refuted or could not check against the real file
	RedactionArtifacts   *int `json:"redaction_artifacts,omitempty"`
	SyntaxFalsePositives *int `json:"syntax_false_positives,omitempty"`
	SyntaxUnchecked      *int `json:"syntax_unchecked,omitempty"`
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
	Ok                 *bool    `json:"ok,omitempty"`
	Failure            *string  `json:"failure,omitempty"`
	// 5.45: files covered by one candidates batch call (optional; absent means 1)
	Files *int `json:"files,omitempty"`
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

type PhasedKpCheck struct {
	Kind   string `json:"kind"`
	Reason string `json:"reason"`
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
	KpCheck    *PhasedKpCheck  `json:"kp_check,omitempty"`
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
	Signals       []PhasedSignal       `json:"signals,omitempty"`
	Unanswered    []PhasedUnanswered   `json:"unanswered,omitempty"`
	Outcome       *PhasedOutcome       `json:"outcome,omitempty"`
	Tiers         []PhasedTier         `json:"tiers,omitempty"`
	Probe         *PhasedProbe         `json:"probe,omitempty"`
	Budget        *PhasedBudget        `json:"budget,omitempty"`
	ReserveUsed   []string             `json:"reserve_used,omitempty"`
}

// ---- 5.24/5.25 (keen-platypus#498, #499): signals, unanswered questions, outcome, tiers, probe, budget ----

// PhasedSignalState is the state a signal ended in.
type PhasedSignalState string

const (
	PhasedSignalRaw          PhasedSignalState = "raw"
	PhasedSignalValidated    PhasedSignalState = "validated"
	PhasedSignalRefuted      PhasedSignalState = "refuted"
	PhasedSignalUnverifiable PhasedSignalState = "unverifiable"
	PhasedSignalNotEvaluated PhasedSignalState = "not_evaluated"
)

func AllPhasedSignalStates() []PhasedSignalState {
	return []PhasedSignalState{PhasedSignalRaw, PhasedSignalValidated, PhasedSignalRefuted, PhasedSignalUnverifiable, PhasedSignalNotEvaluated}
}

// PhasedSignalSource says who raised a signal.
type PhasedSignalSource string

const (
	PhasedSignalLLM     PhasedSignalSource = "llm"
	PhasedSignalScanner PhasedSignalSource = "scanner"
)

func AllPhasedSignalSources() []PhasedSignalSource {
	return []PhasedSignalSource{PhasedSignalLLM, PhasedSignalScanner}
}

// PhasedUnansweredReason is why a matrix question got no valid answer.
type PhasedUnansweredReason string

const (
	PhasedUnansweredBudget  PhasedUnansweredReason = "budget_exhausted"
	PhasedUnansweredCapped  PhasedUnansweredReason = "call_capped"
	PhasedUnansweredBreaker PhasedUnansweredReason = "breaker_open"
	PhasedUnansweredConsent PhasedUnansweredReason = "external_not_authorized"
	PhasedUnansweredFormat  PhasedUnansweredReason = "format_error"
	PhasedUnansweredHarness PhasedUnansweredReason = "harness_error"
)

func AllPhasedUnansweredReasons() []PhasedUnansweredReason {
	return []PhasedUnansweredReason{PhasedUnansweredBudget, PhasedUnansweredCapped, PhasedUnansweredBreaker, PhasedUnansweredConsent, PhasedUnansweredFormat, PhasedUnansweredHarness}
}

// PhasedSignalReason is why a signal is not_evaluated: an unanswered reason, or the claim cap.
type PhasedSignalReason string

const PhasedSignalClaimCap PhasedSignalReason = "claim_cap"

func AllPhasedSignalReasons() []PhasedSignalReason {
	out := []PhasedSignalReason{}
	for _, r := range AllPhasedUnansweredReasons() {
		out = append(out, PhasedSignalReason(r))
	}
	return append(out, PhasedSignalClaimCap)
}

// PhasedOutcomeReason is one reason the KP's result is not conclusive, in precedence order.
type PhasedOutcomeReason string

const (
	PhasedOutcomeRunError         PhasedOutcomeReason = "run_error"
	PhasedOutcomeConsent          PhasedOutcomeReason = "external_not_authorized"
	PhasedOutcomeTierBlocked      PhasedOutcomeReason = "tier_blocked"
	PhasedOutcomeBudget           PhasedOutcomeReason = "budget_exhausted"
	PhasedOutcomeHarnessError     PhasedOutcomeReason = "harness_error"
	PhasedOutcomeFormatError      PhasedOutcomeReason = "format_error"
	PhasedOutcomeNothingReviewed  PhasedOutcomeReason = "nothing_reviewed"
	PhasedOutcomeLLMNotRun        PhasedOutcomeReason = "llm_not_run"
	PhasedOutcomeUnverifiedClaims PhasedOutcomeReason = "unverified_claims"
	PhasedOutcomeClaimsCapped     PhasedOutcomeReason = "claims_capped"
	PhasedOutcomeFilesSkipped     PhasedOutcomeReason = "files_skipped"
	PhasedOutcomeFilesIsolated    PhasedOutcomeReason = "files_isolated"
)

func AllPhasedOutcomeReasons() []PhasedOutcomeReason {
	return []PhasedOutcomeReason{PhasedOutcomeRunError, PhasedOutcomeConsent, PhasedOutcomeTierBlocked, PhasedOutcomeBudget,
		PhasedOutcomeHarnessError, PhasedOutcomeFormatError, PhasedOutcomeNothingReviewed, PhasedOutcomeLLMNotRun,
		PhasedOutcomeUnverifiedClaims, PhasedOutcomeClaimsCapped, PhasedOutcomeFilesSkipped, PhasedOutcomeFilesIsolated}
}

// PhasedProbeResult is what the tier-1 probe did.
type PhasedProbeResult string

const (
	PhasedProbeOk      PhasedProbeResult = "ok"
	PhasedProbeFailed  PhasedProbeResult = "failed"
	PhasedProbeSkipped PhasedProbeResult = "skipped"
	PhasedProbeOff     PhasedProbeResult = "off"
)

func AllPhasedProbeResults() []PhasedProbeResult {
	return []PhasedProbeResult{PhasedProbeOk, PhasedProbeFailed, PhasedProbeSkipped, PhasedProbeOff}
}

// PhasedBreakerState is the breaker of one profile at the end of the run.
type PhasedBreakerState string

const (
	PhasedBreakerClosed PhasedBreakerState = "closed"
	PhasedBreakerOpen   PhasedBreakerState = "open"
)

func AllPhasedBreakerStates() []PhasedBreakerState {
	return []PhasedBreakerState{PhasedBreakerClosed, PhasedBreakerOpen}
}

// PhasedFailureClass is the class of a failed call (5.24, contract 1).
type PhasedFailureClass string

const (
	PhasedFailureUsageLimit   PhasedFailureClass = "usage_limit"
	PhasedFailureBudget       PhasedFailureClass = "budget_exhausted"
	PhasedFailureNoTools      PhasedFailureClass = "no_tools"
	PhasedFailureTimeout      PhasedFailureClass = "timeout"
	PhasedFailureRateLimit    PhasedFailureClass = "rate_limit"
	PhasedFailureEmptyAnswer  PhasedFailureClass = "empty_answer"
	PhasedFailureHarnessError PhasedFailureClass = "harness_error"
	PhasedFailureFormatError  PhasedFailureClass = "format_error"
)

func AllPhasedFailureClasses() []PhasedFailureClass {
	return []PhasedFailureClass{PhasedFailureUsageLimit, PhasedFailureBudget, PhasedFailureNoTools, PhasedFailureTimeout,
		PhasedFailureRateLimit, PhasedFailureEmptyAnswer, PhasedFailureHarnessError, PhasedFailureFormatError}
}

// phasedSignalSeverities: the claim severities plus UNKNOWN (a scanner sensitivity outside them).
func phasedSignalSeverities() []string {
	out := []string{}
	for _, v := range AllPhasedClaimSeverities() {
		out = append(out, string(v))
	}
	return append(out, "UNKNOWN")
}

type PhasedSignal struct {
	ID       string  `json:"id"`
	Source   string  `json:"source"`
	Stage    string  `json:"stage"`
	Tool     string  `json:"tool"`
	Rule     string  `json:"rule"`
	File     string  `json:"file"`
	Line     string  `json:"line"`
	Severity string  `json:"severity"`
	State    string  `json:"state"`
	Reason   *string `json:"reason,omitempty"`
	Tier0    *string `json:"tier0,omitempty"`
}

type PhasedUnanswered struct {
	Stage  string `json:"stage"`
	Target string `json:"target"`
	Reason string `json:"reason"`
}

type PhasedChronic struct {
	Runs   int    `json:"runs"`
	Reason string `json:"reason"`
	Hint   string `json:"hint"`
}

type PhasedOutcome struct {
	Conclusive bool                 `json:"conclusive"`
	Reason     *string              `json:"reason"`
	Reasons    []string             `json:"reasons"`
	Chronic    *PhasedChronic       `json:"chronic,omitempty"`
	Tier0      *PhasedOutcomeTier0  `json:"tier0,omitempty"`
	Stage1     *PhasedOutcomeStage1 `json:"stage1,omitempty"`
	LLM        *PhasedOutcomeLLM    `json:"llm,omitempty"`
}

type PhasedTier struct {
	Profile      string  `json:"profile"`
	Calls        int     `json:"calls"`
	Ok           int     `json:"ok"`
	Secs         int     `json:"secs"`
	Breaker      string  `json:"breaker"`
	BreakerClass *string `json:"breaker_class,omitempty"`
}

type PhasedProbe struct {
	Profile string  `json:"profile"`
	Result  string  `json:"result"`
	Secs    int     `json:"secs"`
	Class   *string `json:"class,omitempty"`
}

type PhasedBudget struct {
	DeadlineS int  `json:"deadline_s"`
	Pct       int  `json:"pct"`
	BudgetS   int  `json:"budget_s"`
	ElapsedS  int  `json:"elapsed_s"`
	Exhausted bool `json:"exhausted"`
	// 5.44: the per-call cap (optional, written with the budget)
	CallCapS     *int `json:"call_cap_s,omitempty"`
	ProbeCapS    *int `json:"probe_cap_s,omitempty"`
	CappedCalls  *int `json:"capped_calls,omitempty"`
	RetriedCalls *int `json:"retried_calls,omitempty"`
	// 5.36: stage 1 and the LLM apart, written when the LLM budget started after stage 1
	Stage1S     *int `json:"stage1_s,omitempty"`
	LlmElapsedS *int `json:"llm_elapsed_s,omitempty"`
	// 5.45: KP_REVIEW_PHASED_PARALLEL for this run (optional)
	Parallel *int `json:"parallel,omitempty"`
	// #553: the largest call, written when the budget or the per-call cap cut something
	TopCall *PhasedTopCall `json:"top_call,omitempty"`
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
	if err := validatePhasedSignals(r); err != nil {
		return err
	}
	if err := validatePhasedOutcome(r); err != nil {
		return err
	}
	if err := validatePhasedStages(r); err != nil {
		return err
	}
	if err := validatePhasedTier0(r); err != nil {
		return err
	}
	if err := validatePhasedRunFields(r); err != nil {
		return err
	}
	return validatePhasedModels(r)
}

// validatePhasedSignals checks signals[] and unanswered[] (keen-platypus#499).
func validatePhasedSignals(r *PhasedReviewReport) error {
	for i, g := range r.Signals {
		if strings.TrimSpace(g.ID) == "" {
			return fmt.Errorf("signals[%d].id: required", i)
		}
		if !phasedEnumIn(g.Source, AllPhasedSignalSources()) {
			return fmt.Errorf("signals[%d].source: not allowed", i)
		}
		if !phasedEnumIn(g.State, AllPhasedSignalStates()) {
			return fmt.Errorf("signals[%d].state: not allowed", i)
		}
		if !phasedEnumIn(g.Severity, phasedSignalSeverities()) {
			return fmt.Errorf("signals[%d].severity: not allowed", i)
		}
		if g.State == string(PhasedSignalNotEvaluated) {
			if g.Reason == nil || !phasedEnumIn(*g.Reason, AllPhasedSignalReasons()) {
				return fmt.Errorf("signals[%d].reason: not_evaluated needs a reason from the enum", i)
			}
		} else if g.Reason != nil {
			return fmt.Errorf("signals[%d].reason: only with state not_evaluated", i)
		}
	}
	for i, u := range r.Unanswered {
		if strings.TrimSpace(u.Stage) == "" || strings.TrimSpace(u.Target) == "" {
			return fmt.Errorf("unanswered[%d]: stage and target required", i)
		}
		if !phasedEnumIn(u.Reason, AllPhasedUnansweredReasons()) {
			return fmt.Errorf("unanswered[%d].reason: not allowed", i)
		}
	}
	return nil
}

// validatePhasedOutcome checks the invariants of outcome (keen-platypus#499): conclusive only with no
// reason, and then status ok and nothing unanswered; reason is reasons[0] or null.
func validatePhasedOutcome(r *PhasedReviewReport) error {
	o := r.Outcome
	if o == nil {
		return nil
	}
	for i, why := range o.Reasons {
		if !phasedEnumIn(why, AllPhasedOutcomeReasons()) {
			return fmt.Errorf("outcome.reasons[%d]: not allowed", i)
		}
	}
	if o.Conclusive != (len(o.Reasons) == 0) {
		return fmt.Errorf("outcome.conclusive: must be true exactly when reasons is empty")
	}
	if len(o.Reasons) == 0 {
		if o.Reason != nil {
			return fmt.Errorf("outcome.reason: must be null when reasons is empty")
		}
	} else if o.Reason == nil || *o.Reason != o.Reasons[0] {
		return fmt.Errorf("outcome.reason: must be reasons[0]")
	}
	if o.Conclusive && (r.Status != string(PhasedStatusOK) || len(r.Unanswered) > 0) {
		return fmt.Errorf("outcome.conclusive: needs status ok and no unanswered question")
	}
	if c := o.Chronic; c != nil {
		if c.Runs < 2 || c.Runs > 50 || !phasedEnumIn(c.Reason, AllPhasedOutcomeReasons()) || strings.TrimSpace(c.Hint) == "" {
			return fmt.Errorf("outcome.chronic: invalid")
		}
	}
	return nil
}

// validatePhasedRunFields checks tiers[], probe, budget and calls[].failure (keen-platypus#498).
func validatePhasedRunFields(r *PhasedReviewReport) error {
	for i, tr := range r.Tiers {
		if strings.TrimSpace(tr.Profile) == "" || tr.Calls < 0 || tr.Ok < 0 || tr.Ok > tr.Calls || tr.Secs < 0 {
			return fmt.Errorf("tiers[%d]: invalid counts", i)
		}
		if !phasedEnumIn(tr.Breaker, AllPhasedBreakerStates()) {
			return fmt.Errorf("tiers[%d].breaker: not allowed", i)
		}
		open := tr.Breaker == string(PhasedBreakerOpen)
		if open != (tr.BreakerClass != nil) || !optEnum(tr.BreakerClass, AllPhasedFailureClasses()) {
			return fmt.Errorf("tiers[%d].breaker_class: only with breaker open, from the enum", i)
		}
	}
	if p := r.Probe; p != nil {
		if !phasedEnumIn(p.Result, AllPhasedProbeResults()) || p.Secs < 0 {
			return fmt.Errorf("probe.result: not allowed")
		}
		failed := p.Result == string(PhasedProbeFailed)
		if failed != (p.Class != nil) || !optEnum(p.Class, AllPhasedFailureClasses()) {
			return fmt.Errorf("probe.class: only with result failed, from the enum")
		}
	}
	if b := r.Budget; b != nil {
		if b.DeadlineS < 1 || b.DeadlineS > 604800 || b.Pct < 1 || b.Pct > 100 || b.BudgetS < 0 || b.ElapsedS < 0 {
			return fmt.Errorf("budget: invalid")
		}
		if (b.CallCapS != nil && *b.CallCapS < 1) || (b.ProbeCapS != nil && *b.ProbeCapS < 1) ||
			(b.CappedCalls != nil && *b.CappedCalls < 0) || (b.RetriedCalls != nil && *b.RetriedCalls < 0) {
			return fmt.Errorf("budget: per-call cap fields out of range")
		}
		if b.RetriedCalls != nil && *b.RetriedCalls > 0 && (b.CappedCalls == nil || *b.RetriedCalls > *b.CappedCalls) {
			return fmt.Errorf("budget: retried_calls above capped_calls")
		}
		if (b.Stage1S != nil && *b.Stage1S < 0) || (b.LlmElapsedS != nil && *b.LlmElapsedS < 0) {
			return fmt.Errorf("budget: stage1_s or llm_elapsed_s negative")
		}
		if b.Parallel != nil && *b.Parallel < 1 {
			return fmt.Errorf("budget: parallel out of range")
		}
		if err := b.TopCall.validate(); err != nil {
			return err
		}
	}
	for i, c := range r.Calls {
		if c.Files != nil && *c.Files < 1 {
			return fmt.Errorf("calls[%d].files: out of range", i)
		}
		if !optEnum(c.Failure, AllPhasedFailureClasses()) {
			return fmt.Errorf("calls[%d].failure: not allowed", i)
		}
	}
	return nil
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
	return validatePhasedSyntaxCounters(r)
}

// validatePhasedSyntaxCounters: the optional counters of keen-platypus#533 are never negative, the two
// refuting ones never exceed counters.refuted, and syntax_unchecked never exceeds counters.confirmed.
func validatePhasedSyntaxCounters(r *PhasedReviewReport) error {
	val := func(p *int) int {
		if p == nil {
			return 0
		}
		return *p
	}
	c := r.Counters
	for name, p := range map[string]*int{"redaction_artifacts": c.RedactionArtifacts,
		"syntax_false_positives": c.SyntaxFalsePositives, "syntax_unchecked": c.SyntaxUnchecked} {
		if val(p) < 0 {
			return fmt.Errorf("counters.%s: negative", name)
		}
	}
	if val(c.RedactionArtifacts)+val(c.SyntaxFalsePositives) > c.Refuted {
		return fmt.Errorf("counters.redaction_artifacts + syntax_false_positives: above counters.refuted")
	}
	if val(c.SyntaxUnchecked) > c.Confirmed {
		return fmt.Errorf("counters.syntax_unchecked: above counters.confirmed")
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
