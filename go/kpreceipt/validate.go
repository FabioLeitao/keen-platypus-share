package kpreceipt

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"strings"
	"time"
)

var immutableSHARe = regexp.MustCompile(`^([0-9a-f]{40}|[0-9a-f]{64})$`)
var sha256HexRE = regexp.MustCompile(`^[0-9a-f]{64}$`)
var runIDRE = regexp.MustCompile(`^[0-9a-f]{32}$`)

func validCoverage(s CoverageState) bool {
	switch s {
	case CoverageNotApplicable, CoverageNotInstalled, CoverageNotAuthorized, CoverageFailed, CoverageNotRun, CoverageNotConfigured, CoverageCompleted:
		return true
	default:
		return false
	}
}

func validEgress(s EgressState) bool {
	switch s {
	case EgressLocalOnly, EgressExternalOptIn, EgressUnavailable:
		return true
	default:
		return false
	}
}

func validCandidate(s CandidateState) bool {
	switch s {
	case CandidateSuspected, CandidateValidating, CandidateConfirmed, CandidateDismissed, CandidateInconclusive:
		return true
	default:
		return false
	}
}

// ParseRunReceipt decodes JSON with DisallowUnknownFields and runs semantic validation.
func ParseRunReceipt(r io.Reader) (*RunReceipt, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	if err := checkStrictJSON(data); err != nil {
		return nil, fmt.Errorf("decode run receipt: %w", err)
	}
	if err := CheckExactJSONKeys(data, RunReceipt{}); err != nil {
		return nil, fmt.Errorf("decode run receipt: %w", err)
	}
	if err := checkRequiredReceiptFields(data); err != nil {
		return nil, fmt.Errorf("decode run receipt: %w", err)
	}
	var peek struct {
		SchemaVersion string `json:"schema_version"`
	}
	if err := json.Unmarshal(data, &peek); err != nil {
		return nil, fmt.Errorf("decode run receipt: %w", err)
	}
	if err := checkReceiptSchemaVersion(peek.SchemaVersion); err != nil {
		return nil, err
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	var receipt RunReceipt
	if err := dec.Decode(&receipt); err != nil {
		return nil, fmt.Errorf("decode run receipt: %w", err)
	}
	if err := ValidateRunReceipt(&receipt); err != nil {
		return nil, err
	}
	return &receipt, nil
}

// ValidateRunReceipt checks semantic invariants on an already-decoded receipt.
func ValidateRunReceipt(receipt *RunReceipt) error {
	if receipt == nil {
		return fmt.Errorf("receipt is nil")
	}
	if err := validateReceiptTextHygiene(receipt); err != nil {
		return err
	}
	if err := checkReceiptSchemaVersion(receipt.SchemaVersion); err != nil {
		return err
	}
	_, minor, err := ParseSchemaVersion(receipt.SchemaVersion)
	if err != nil {
		return err
	}
	if minor == 0 {
		if receipt.Harness != nil {
			return fmt.Errorf("harness requires schema_version >= 1.1")
		}
		for i, tool := range receipt.Tools {
			if tool.Digest != "" {
				return fmt.Errorf("tools[%d].digest requires schema_version >= 1.1", i)
			}
		}
	}
	if minor < 2 {
		for i, tool := range receipt.Tools {
			if len(tool.SignalIDs) > 0 {
				return fmt.Errorf("tools[%d].signal_ids requires schema_version >= 1.2", i)
			}
		}
		if receipt.InventoryDigest != "" {
			return fmt.Errorf("inventory_digest requires schema_version >= 1.2")
		}
		if receipt.InventoryTruncated {
			return fmt.Errorf("inventory_truncated requires schema_version >= 1.2")
		}
	}
	if receipt.InventoryTruncation != nil && minor < 8 {
		return fmt.Errorf("inventory_truncation requires schema_version >= 1.8")
	}
	if err := validateInventoryTruncation(receipt); err != nil {
		return err
	}
	if minor < 3 {
		if receipt.CandidatesSummary != nil {
			return fmt.Errorf("candidates_summary requires schema_version >= 1.3")
		}
		for i, f := range receipt.Findings {
			if len(f.Confirmations) > 0 {
				return fmt.Errorf("finding[%d].confirmations requires schema_version >= 1.3", i)
			}
			if f.CandidateState == CandidateConfirmed {
				return fmt.Errorf("finding[%d].candidate_state confirmed requires schema_version >= 1.3", i)
			}
		}
	}
	if minor < 5 {
		if receipt.RunID != "" {
			return fmt.Errorf("run_id requires schema_version >= 1.5")
		}
	} else {
		if err := requireNonEmptyBounded("run_id", receipt.RunID, MaxLenRunID); err != nil {
			return err
		}
		if !runIDRE.MatchString(receipt.RunID) {
			return fmt.Errorf("run_id must be 32-char lowercase hex")
		}
	}
	if minor < 4 {
		if receipt.Surface != "" {
			return fmt.Errorf("surface requires schema_version >= 1.4")
		}
	} else if receipt.Surface != "" {
		if err := boundedOptional("surface", receipt.Surface, MaxLenSurface); err != nil {
			return err
		}
		if !validRunSurface(receipt.Surface) {
			return fmt.Errorf("surface %q is not a valid surface", receipt.Surface)
		}
	}
	if receipt.InventoryDigest != "" && !sha256HexRE.MatchString(receipt.InventoryDigest) {
		return fmt.Errorf("inventory_digest must be 64-char lowercase sha256 hex")
	}
	if err := requireNonEmptyBounded("repo", receipt.Repo, MaxLenRepo); err != nil {
		return err
	}
	if err := requireNonEmptyBounded("mission", receipt.Mission, MaxLenMission); err != nil {
		return err
	}
	if err := requireNonEmptyBounded("scope", receipt.Scope, MaxLenScope); err != nil {
		return err
	}
	if !immutableSHARe.MatchString(receipt.BaseSHA) {
		return fmt.Errorf("base_sha must be 40- or 64-char lowercase hex")
	}
	if !immutableSHARe.MatchString(receipt.HeadSHA) {
		return fmt.Errorf("head_sha must be 40- or 64-char lowercase hex")
	}
	if !sha256HexRE.MatchString(receipt.InstructionsDigest) {
		return fmt.Errorf("instructions_digest must be 64-char lowercase sha256 hex")
	}
	if !validEgress(receipt.Egress.State) {
		return fmt.Errorf("egress.state %q is not a valid egress state", receipt.Egress.State)
	}
	if receipt.Egress.State == EgressExternalOptIn {
		if strings.TrimSpace(receipt.Egress.Provider) == "" {
			return fmt.Errorf("egress.provider is required when state is external_opt_in")
		}
		if strings.TrimSpace(receipt.Egress.Model) == "" {
			return fmt.Errorf("egress.model is required when state is external_opt_in")
		}
		if strings.TrimSpace(receipt.Egress.Tier) == "" {
			return fmt.Errorf("egress.tier is required when state is external_opt_in")
		}
	}
	if err := boundedOptional("egress.provider", receipt.Egress.Provider, MaxLenProvider); err != nil {
		return err
	}
	if err := boundedOptional("egress.model", receipt.Egress.Model, MaxLenModel); err != nil {
		return err
	}
	if err := boundedOptional("egress.tier", receipt.Egress.Tier, MaxLenTier); err != nil {
		return err
	}
	if err := validateRFC3339UTC(receipt.Timings.StartedAt); err != nil {
		return fmt.Errorf("timings.started_at: %w", err)
	}
	if err := validateRFC3339UTC(receipt.Timings.FinishedAt); err != nil {
		return fmt.Errorf("timings.finished_at: %w", err)
	}
	startedAt, err := parseRFC3339UTC(receipt.Timings.StartedAt)
	if err != nil {
		return fmt.Errorf("timings.started_at: %w", err)
	}
	finishedAt, err := parseRFC3339UTC(receipt.Timings.FinishedAt)
	if err != nil {
		return fmt.Errorf("timings.finished_at: %w", err)
	}
	if finishedAt.Before(startedAt) {
		return fmt.Errorf("timings.finished_at must be >= timings.started_at")
	}
	if err := validateSnapshotAges(minor, finishedAt, receipt.SnapshotAges); err != nil {
		return err
	}
	if receipt.Timings.DurationMS != nil && *receipt.Timings.DurationMS < 0 {
		return fmt.Errorf("timings.duration_ms must be >= 0")
	}
	if receipt.Usage != nil {
		if err := validateUsageRecord(receipt.Usage); err != nil {
			return err
		}
	}
	if receipt.Model != nil {
		if err := boundedOptional("model.requested", receipt.Model.Requested, MaxLenModel); err != nil {
			return err
		}
		if err := boundedOptional("model.effective", receipt.Model.Effective, MaxLenModel); err != nil {
			return err
		}
	}
	if receipt.ClaimsDropped != nil {
		if receipt.ClaimsDropped.Count < 0 {
			return fmt.Errorf("claims_dropped.count must be >= 0")
		}
		if !sha256HexRE.MatchString(receipt.ClaimsDropped.ReasonsDigest) {
			return fmt.Errorf("claims_dropped.reasons_digest must be 64-char lowercase sha256 hex")
		}
	}

	if len(receipt.Tools) == 0 {
		return fmt.Errorf("tools must list per-tool coverage (at least one tool)")
	}

	coverageByTool := make(map[string]CoverageState, len(receipt.Tools))
	toolNameKeys := make(map[string]string, len(receipt.Tools))
	for i, tool := range receipt.Tools {
		if err := requireNonEmptyBounded(fmt.Sprintf("tools[%d].name", i), tool.Name, MaxLenToolName); err != nil {
			return err
		}
		if err := validateToolName(fmt.Sprintf("tools[%d].name", i), tool.Name); err != nil {
			return err
		}
		if err := boundedOptional(fmt.Sprintf("tools[%d].version", i), tool.Version, MaxLenToolVersion); err != nil {
			return err
		}
		if !validCoverage(tool.Coverage) {
			return fmt.Errorf("tools[%d].coverage %q is not a valid coverage state", i, tool.Coverage)
		}
		if minor < 6 && tool.Coverage == CoverageNotConfigured {
			return fmt.Errorf("tools[%d].coverage not_configured requires schema_version >= 1.6", i)
		}
		if tool.Coverage == CoverageCompleted || tool.Coverage == CoverageFailed {
			if strings.TrimSpace(tool.Version) == "" {
				return fmt.Errorf("tools[%d].version is required when coverage is %q", i, tool.Coverage)
			}
		}
		if tool.Path != "" {
			if !isAbsoluteToolPath(tool.Path) {
				return fmt.Errorf("tools[%d].path must be absolute when present, got %q", i, tool.Path)
			}
			if err := boundedOptional(fmt.Sprintf("tools[%d].path", i), tool.Path, MaxLenToolPath); err != nil {
				return err
			}
			if err := validateCanonicalToolPath(tool.Path); err != nil {
				return fmt.Errorf("tools[%d].path: %w", i, err)
			}
		}
		if tool.Digest != "" && !sha256HexRE.MatchString(tool.Digest) {
			return fmt.Errorf("tools[%d].digest must be 64-char lowercase sha256 hex", i)
		}
		if minor < 4 {
			if tool.CoverageReason != "" {
				return fmt.Errorf("tools[%d].coverage_reason requires schema_version >= 1.4", i)
			}
			if tool.Module != "" {
				return fmt.Errorf("tools[%d].module requires schema_version >= 1.4", i)
			}
		} else if tool.CoverageReason != "" {
			if err := boundedOptional(fmt.Sprintf("tools[%d].coverage_reason", i), tool.CoverageReason, MaxLenCoverageReason); err != nil {
				return err
			}
		}
		if minor >= 4 && tool.Module != "" {
			if err := boundedOptional(fmt.Sprintf("tools[%d].module", i), tool.Module, MaxLenModuleID); err != nil {
				return err
			}
		}
		for j, sid := range tool.SignalIDs {
			if err := requireNonEmptyBounded(fmt.Sprintf("tools[%d].signal_ids[%d]", i, j), sid, MaxLenSignalID); err != nil {
				return err
			}
		}
		if _, dup := coverageByTool[tool.Name]; dup {
			return fmt.Errorf("duplicate tools[].name %q", tool.Name)
		}
		key := normalizeToolNameKey(tool.Name)
		if prev, dup := toolNameKeys[key]; dup {
			return fmt.Errorf("duplicate tools[].name (case-insensitive) %q and %q", prev, tool.Name)
		}
		toolNameKeys[key] = tool.Name
		coverageByTool[tool.Name] = tool.Coverage
	}

	if receipt.Harness != nil {
		if err := validateHarness(receipt.Harness); err != nil {
			return err
		}
	}

	if err := validateCandidatesSummary(receipt); err != nil {
		return err
	}
	for i, f := range receipt.Findings {
		if err := validateFinding(i, f, receipt.BaseSHA, receipt.HeadSHA, minor); err != nil {
			return err
		}
		cov, ok := coverageByTool[f.Tool]
		if !ok {
			return fmt.Errorf("finding[%d] tool %q is not listed in tools[]", i, f.Tool)
		}
		if cov == CoverageFailed {
			return fmt.Errorf("finding[%d] tool %q has coverage failed: failed tools never yield findings", i, f.Tool)
		}
		if cov != CoverageCompleted {
			return fmt.Errorf("finding[%d] tool %q has coverage %q: findings require completed coverage", i, f.Tool, cov)
		}
	}

	return nil
}

func validateFinding(i int, f Finding, baseSHA, headSHA string, minor int) error {
	if err := requireNonEmptyBounded(fmt.Sprintf("finding[%d].rule_id", i), f.RuleID, MaxLenRuleID); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(fmt.Sprintf("finding[%d].tool", i), f.Tool, MaxLenToolName); err != nil {
		return err
	}
	if err := validateToolName(fmt.Sprintf("finding[%d].tool", i), f.Tool); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(fmt.Sprintf("finding[%d].tool_severity", i), f.ToolSeverity, MaxLenToolSeverity); err != nil {
		return err
	}
	if !validCandidate(f.CandidateState) {
		return fmt.Errorf("finding[%d].candidate_state %q is not valid", i, f.CandidateState)
	}
	if err := validateLocation(i, f.Tool, f.RuleID, f.Location, baseSHA, headSHA); err != nil {
		return err
	}
	if minor >= 3 {
		if err := validateFindingConfirmations(i, f); err != nil {
			return err
		}
	}
	if err := validateFindingHistory(i, f, minor); err != nil {
		return err
	}
	if f.CandidateReason != "" && minor < 9 {
		return fmt.Errorf("finding[%d].candidate_reason requires schema_version >= 1.9", i)
	}
	if f.CandidateReason != "" {
		if err := boundedOptional(fmt.Sprintf("finding[%d].candidate_reason", i), f.CandidateReason, MaxLenCandidateReason); err != nil {
			return err
		}
	}
	if minor < 4 && f.Module != "" {
		return fmt.Errorf("finding[%d].module requires schema_version >= 1.4", i)
	}
	if minor >= 4 && f.Module != "" {
		if err := boundedOptional(fmt.Sprintf("finding[%d].module", i), f.Module, MaxLenModuleID); err != nil {
			return err
		}
	}
	return nil
}

func validateFindingHistory(i int, f Finding, minor int) error {
	if f.Commit == "" && f.ExistsAtHead == nil {
		return nil
	}
	if minor < 7 {
		if f.Commit != "" {
			return fmt.Errorf("finding[%d].commit requires schema_version >= 1.7", i)
		}
		return fmt.Errorf("finding[%d].exists_at_head requires schema_version >= 1.7", i)
	}
	if f.Commit == "" || f.ExistsAtHead == nil {
		return fmt.Errorf("finding[%d] commit and exists_at_head must be set together", i)
	}
	if !immutableSHARe.MatchString(f.Commit) {
		return fmt.Errorf("finding[%d].commit must be 40- or 64-char lowercase hex", i)
	}
	return nil
}

func validConfirmationSource(s ConfirmationSource) bool {
	switch s {
	case ConfirmationDeterministic, ConfirmationHuman, ConfirmationLLM:
		return true
	default:
		return false
	}
}

func validateFindingConfirmations(i int, f Finding) error {
	for j, c := range f.Confirmations {
		prefix := fmt.Sprintf("finding[%d].confirmations[%d]", i, j)
		if !validConfirmationSource(c.Source) {
			return fmt.Errorf("%s.source %q is not valid", prefix, c.Source)
		}
		if err := requireNonEmptyBounded(prefix+".tool", c.Tool, MaxLenToolName); err != nil {
			return err
		}
		if err := validateToolName(prefix+".tool", c.Tool); err != nil {
			return err
		}
		if err := requireNonEmptyBounded(prefix+".evidence", c.Evidence, MaxLenConfirmationEvidence); err != nil {
			return err
		}
	}
	if f.CandidateState == CandidateConfirmed {
		if !findingHasNonLLMConfirmation(f) {
			return fmt.Errorf("finding[%d].candidate_state confirmed requires at least one deterministic or human confirmation", i)
		}
	}
	return nil
}

func findingHasNonLLMConfirmation(f Finding) bool {
	for _, c := range f.Confirmations {
		if c.Source == ConfirmationDeterministic || c.Source == ConfirmationHuman {
			return true
		}
	}
	return false
}

func validateLocation(findingIdx int, tool, ruleID string, loc Location, baseSHA, headSHA string) error {
	if err := requireNonEmptyBounded(fmt.Sprintf("finding[%d].location.path", findingIdx), loc.Path, MaxLenFindingPath); err != nil {
		return err
	}
	if err := validateRepoRelativeLocationPath(loc.Path); err != nil {
		return fmt.Errorf(
			"finding[%d] tool %q rule_id %q path %q: %s",
			findingIdx,
			boundedDiagnosticIdentifier(tool),
			boundedDiagnosticIdentifier(ruleID),
			boundedDiagnosticPath(loc.Path),
			err.Error(),
		)
	}
	if loc.StartLine < 1 || loc.EndLine < 1 {
		return fmt.Errorf("finding[%d].location line numbers must be >= 1", findingIdx)
	}
	if loc.EndLine < loc.StartLine {
		return fmt.Errorf("finding[%d].location.end_line must be >= start_line", findingIdx)
	}
	if !immutableSHARe.MatchString(loc.SnapshotSHA) {
		return fmt.Errorf("finding[%d].location.snapshot_sha must be 40- or 64-char lowercase hex", findingIdx)
	}
	if loc.SnapshotSHA != baseSHA && loc.SnapshotSHA != headSHA {
		return fmt.Errorf("finding[%d].location.snapshot_sha must equal base_sha or head_sha", findingIdx)
	}
	return nil
}

func requireNonEmptyBounded(field, val string, max int) error {
	if strings.TrimSpace(val) == "" {
		return fmt.Errorf("%s is required", field)
	}
	if len(val) > max {
		return fmt.Errorf("%s exceeds max length %d", field, max)
	}
	return nil
}

func boundedOptional(field, val string, max int) error {
	if val == "" {
		return nil
	}
	if len(val) > max {
		return fmt.Errorf("%s exceeds max length %d", field, max)
	}
	return nil
}

func parseRFC3339UTC(raw string) (time.Time, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return time.Time{}, fmt.Errorf("required")
	}
	if !strings.HasSuffix(raw, "Z") {
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	t, err := time.Parse(time.RFC3339Nano, raw)
	if err != nil {
		t, err = time.Parse(time.RFC3339, raw)
	}
	if err != nil {
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	if t.Location() != time.UTC {
		return time.Time{}, fmt.Errorf("must be UTC")
	}
	return t, nil
}

func validateRFC3339UTC(raw string) error {
	_, err := parseRFC3339UTC(raw)
	return err
}

func validateHarness(h *HarnessRecord) error {
	if err := requireNonEmptyBounded("harness.name", h.Name, MaxLenHarnessName); err != nil {
		return err
	}
	if err := requireNonEmptyBounded("harness.version", h.Version, MaxLenHarnessVersion); err != nil {
		return err
	}
	if err := requireNonEmptyBounded("harness.mode", h.Mode, MaxLenHarnessMode); err != nil {
		return err
	}
	if err := requireNonEmptyBounded("harness.profile", h.Profile, MaxLenProfile); err != nil {
		return err
	}
	return nil
}

func validateUsageRecord(u *UsageRecord) error {
	if u.Input != nil && *u.Input < 0 {
		return fmt.Errorf("usage.input must be >= 0")
	}
	if u.Output != nil && *u.Output < 0 {
		return fmt.Errorf("usage.output must be >= 0")
	}
	if u.Cached != nil && *u.Cached < 0 {
		return fmt.Errorf("usage.cached must be >= 0")
	}
	return nil
}

func validateInventoryTruncation(receipt *RunReceipt) error {
	t := receipt.InventoryTruncation
	if t == nil {
		return nil
	}
	if !receipt.InventoryTruncated {
		return fmt.Errorf("inventory_truncation requires inventory_truncated true")
	}
	if len(t.Reasons) == 0 || len(t.Reasons) > 2 {
		return fmt.Errorf("inventory_truncation.reasons must list file_bytes and/or file_count")
	}
	seen := map[string]bool{}
	for _, reason := range t.Reasons {
		if reason != "file_bytes" && reason != "file_count" {
			return fmt.Errorf("inventory_truncation.reasons has unknown value %q", reason)
		}
		if seen[reason] {
			return fmt.Errorf("inventory_truncation.reasons repeats %q", reason)
		}
		seen[reason] = true
	}
	if t.MaxFileBytes <= 0 || t.MaxFiles <= 0 {
		return fmt.Errorf("inventory_truncation caps must be positive")
	}
	return nil
}
