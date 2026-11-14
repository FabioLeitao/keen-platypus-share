package kpbaseline

// BaselineFile is the triaged finding baseline stored in the target repository.
type BaselineFile struct {
	SchemaVersion string          `json:"schema_version"`
	Mission       string          `json:"mission"`
	UpdatedAt     string          `json:"updated_at"`
	Findings      []BaselineEntry `json:"findings"`
}

// BaselineEntry is one triaged fingerprint in the baseline file.
type BaselineEntry struct {
	Fingerprint string `json:"fingerprint"`
	RuleID      string `json:"rule_id"`
	Tool        string `json:"tool"`
	Path        string `json:"path"`
	Note        string `json:"note,omitempty"`
}

// SuppressionsFile holds time-bounded suppressions for the target repository.
type SuppressionsFile struct {
	SchemaVersion string             `json:"schema_version"`
	Suppressions  []SuppressionEntry `json:"suppressions"`
}

// SuppressionEntry suppresses one fingerprint until expires_at (UTC).
type SuppressionEntry struct {
	Fingerprint string `json:"fingerprint"`
	Reason      string `json:"reason"`
	Owner       string `json:"owner"`
	ExpiresAt   string `json:"expires_at"`
}
