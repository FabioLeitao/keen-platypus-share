package kpreceipt

// CoverageState is the per-tool coverage vocabulary (plan §Coverage states).
type CoverageState string

const (
	CoverageNotApplicable CoverageState = "not_applicable"
	CoverageNotInstalled  CoverageState = "not_installed"
	CoverageNotAuthorized CoverageState = "not_authorized"
	CoverageFailed        CoverageState = "failed"
	CoverageNotRun        CoverageState = "not_run"
	CoverageNotConfigured CoverageState = "not_configured"
	CoverageCompleted     CoverageState = "completed"
)

// AllCoverageStates lists every valid coverage state (schema parity).
var AllCoverageStates = []CoverageState{
	CoverageNotApplicable,
	CoverageNotInstalled,
	CoverageNotAuthorized,
	CoverageFailed,
	CoverageNotRun,
	CoverageNotConfigured,
	CoverageCompleted,
}

// EgressState is the egress policy vocabulary (ADR-0014).
type EgressState string

const (
	EgressLocalOnly     EgressState = "local_only"
	EgressExternalOptIn EgressState = "external_opt_in"
	EgressUnavailable   EgressState = "unavailable"
)

// AllEgressStates lists every valid egress state (schema parity).
var AllEgressStates = []EgressState{
	EgressLocalOnly,
	EgressExternalOptIn,
	EgressUnavailable,
}

// CandidateState is the per-finding candidate vocabulary (plan §Candidate states).
type CandidateState string

const (
	CandidateSuspected    CandidateState = "suspected"
	CandidateValidating   CandidateState = "validating"
	CandidateConfirmed    CandidateState = "confirmed"
	CandidateDismissed    CandidateState = "dismissed"
	CandidateInconclusive CandidateState = "inconclusive"
)

// AllCandidateStates lists every valid candidate state (schema parity).
var AllCandidateStates = []CandidateState{
	CandidateSuspected,
	CandidateValidating,
	CandidateConfirmed,
	CandidateDismissed,
	CandidateInconclusive,
}

// Verdict is the aggregate run outcome for code-security receipts.
type Verdict string

const (
	VerdictClean      Verdict = "clean"
	VerdictIncomplete Verdict = "incomplete"
	VerdictFindings   Verdict = "findings"
)

type Timings struct {
	StartedAt  string `json:"started_at"`
	FinishedAt string `json:"finished_at"`
	DurationMS *int64 `json:"duration_ms,omitempty"`
}

type ToolRecord struct {
	Name           string        `json:"name"`
	Version        string        `json:"version"`
	Path           string        `json:"path,omitempty"`
	Digest         string        `json:"digest,omitempty"`
	Coverage       CoverageState `json:"coverage"`
	CoverageReason string        `json:"coverage_reason,omitempty"`
	Module         string        `json:"module,omitempty"`
	SignalIDs      []string      `json:"signal_ids,omitempty"`
}

// HarnessRecord identifies the execution harness (optional v1.1).
type HarnessRecord struct {
	Name    string `json:"name"`
	Version string `json:"version"`
	Mode    string `json:"mode"`
	Profile string `json:"profile"`
}

type EgressRecord struct {
	State    EgressState `json:"state"`
	Provider string      `json:"provider,omitempty"`
	Model    string      `json:"model,omitempty"`
	Tier     string      `json:"tier,omitempty"`
}

type ModelRecord struct {
	Requested string `json:"requested,omitempty"`
	Effective string `json:"effective,omitempty"`
}

type UsageRecord struct {
	Input  *int64 `json:"input,omitempty"`
	Output *int64 `json:"output,omitempty"`
	Cached *int64 `json:"cached,omitempty"`
}

type ClaimsDropped struct {
	Count         int64  `json:"count"`
	ReasonsDigest string `json:"reasons_digest"`
}

type Location struct {
	Path        string `json:"path"`
	StartLine   int    `json:"start_line"`
	EndLine     int    `json:"end_line"`
	SnapshotSHA string `json:"snapshot_sha"`
}

// ConfirmationSource records who attested a candidate transition (#239).
type ConfirmationSource string

const (
	ConfirmationDeterministic ConfirmationSource = "deterministic"
	ConfirmationHuman         ConfirmationSource = "human"
	ConfirmationLLM           ConfirmationSource = "llm"
)

// AllConfirmationSources lists valid confirmation sources (schema parity).
var AllConfirmationSources = []ConfirmationSource{
	ConfirmationDeterministic,
	ConfirmationHuman,
	ConfirmationLLM,
}

// Confirmation is one attestation that a candidate reached a mission state (#239).
type Confirmation struct {
	Source   ConfirmationSource `json:"source"`
	Tool     string             `json:"tool"`
	Evidence string             `json:"evidence"`
}

type Finding struct {
	RuleID          string         `json:"rule_id"`
	Tool            string         `json:"tool"`
	Module          string         `json:"module,omitempty"`
	Location        Location       `json:"location"`
	ToolSeverity    string         `json:"tool_severity"`
	CandidateState  CandidateState `json:"candidate_state"`
	CandidateReason string         `json:"candidate_reason,omitempty"`
	Confirmations   []Confirmation `json:"confirmations,omitempty"`
	// Commit is the full commit SHA for a gitleaks git hit (schema >= 1.7).
	// Empty for working-tree hits. The short form is a display prefix, not a second field.
	Commit string `json:"commit,omitempty"`
	// ExistsAtHead reports whether Location.Path exists at the scanned HEAD.
	// Nil when Commit is empty. False does not mean the secret is gone from history.
	ExistsAtHead *bool `json:"exists_at_head,omitempty"`
}

// InventoryTruncation names which walk cap fired (schema >= 1.8).
// Present only when InventoryTruncated is true.
type InventoryTruncation struct {
	Reasons      []string `json:"reasons"`
	MaxFileBytes int      `json:"max_file_bytes"`
	MaxFiles     int      `json:"max_files"`
}

type RunReceipt struct {
	SchemaVersion       string               `json:"schema_version"`
	RunID               string               `json:"run_id,omitempty"`
	Surface             string               `json:"surface,omitempty"`
	Repo                string               `json:"repo"`
	Mission             string               `json:"mission"`
	BaseSHA             string               `json:"base_sha"`
	HeadSHA             string               `json:"head_sha"`
	Scope               string               `json:"scope"`
	InventoryDigest     string               `json:"inventory_digest,omitempty"`
	InventoryTruncated  bool                 `json:"inventory_truncated,omitempty"`
	InventoryTruncation *InventoryTruncation `json:"inventory_truncation,omitempty"`
	Tools               []ToolRecord         `json:"tools"`
	Egress              EgressRecord         `json:"egress"`
	InstructionsDigest  string               `json:"instructions_digest"`
	Timings             Timings              `json:"timings"`
	Findings            []Finding            `json:"findings"`
	Model               *ModelRecord         `json:"model,omitempty"`
	Usage               *UsageRecord         `json:"usage,omitempty"`
	ClaimsDropped       *ClaimsDropped       `json:"claims_dropped,omitempty"`
	Harness             *HarnessRecord       `json:"harness,omitempty"`
	CandidatesSummary   *CandidatesSummary   `json:"candidates_summary,omitempty"`
	SnapshotAges        []SnapshotAge        `json:"snapshot_ages,omitempty"`
}
