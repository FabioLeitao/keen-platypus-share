package kpbaseline

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"regexp"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

var fingerprintSHA256RE = regexp.MustCompile(`^[0-9a-f]{64}$`)

// ParseBaseline decodes JSON with DisallowUnknownFields and runs semantic validation.
func ParseBaseline(r io.Reader) (*BaselineFile, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	if err := kpreceipt.CheckStrictJSON(data); err != nil {
		return nil, fmt.Errorf("decode baseline: %w", err)
	}
	if err := kpreceipt.CheckExactJSONKeys(data, BaselineFile{}); err != nil {
		return nil, fmt.Errorf("decode baseline: %w", err)
	}
	var peek struct {
		SchemaVersion string `json:"schema_version"`
	}
	if err := json.Unmarshal(data, &peek); err != nil {
		return nil, fmt.Errorf("decode baseline: %w", err)
	}
	if err := checkBaselineSchemaVersion(peek.SchemaVersion); err != nil {
		return nil, err
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	var doc BaselineFile
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("decode baseline: %w", err)
	}
	if err := ValidateBaseline(&doc); err != nil {
		return nil, err
	}
	return &doc, nil
}

// ParseSuppressions decodes JSON with DisallowUnknownFields and runs semantic validation.
func ParseSuppressions(r io.Reader) (*SuppressionsFile, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	if err := kpreceipt.CheckStrictJSON(data); err != nil {
		return nil, fmt.Errorf("decode suppressions: %w", err)
	}
	if err := kpreceipt.CheckExactJSONKeys(data, SuppressionsFile{}); err != nil {
		return nil, fmt.Errorf("decode suppressions: %w", err)
	}
	var peek struct {
		SchemaVersion string `json:"schema_version"`
	}
	if err := json.Unmarshal(data, &peek); err != nil {
		return nil, fmt.Errorf("decode suppressions: %w", err)
	}
	if err := checkBaselineSchemaVersion(peek.SchemaVersion); err != nil {
		return nil, err
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	var doc SuppressionsFile
	if err := dec.Decode(&doc); err != nil {
		return nil, fmt.Errorf("decode suppressions: %w", err)
	}
	if err := ValidateSuppressions(&doc); err != nil {
		return nil, err
	}
	return &doc, nil
}

// ValidateBaseline checks semantic invariants on an already-decoded baseline file.
func ValidateBaseline(doc *BaselineFile) error {
	if doc == nil {
		return fmt.Errorf("baseline is nil")
	}
	if err := checkBaselineSchemaVersion(doc.SchemaVersion); err != nil {
		return err
	}
	if doc.Mission != missionCodeSecurity {
		return fmt.Errorf("mission must be %q", missionCodeSecurity)
	}
	if err := validateRFC3339UTC(doc.UpdatedAt); err != nil {
		return fmt.Errorf("updated_at: %w", err)
	}
	seen := make(map[string]int, len(doc.Findings))
	for i, entry := range doc.Findings {
		if err := validateBaselineEntry(i, entry); err != nil {
			return err
		}
		if prev, ok := seen[entry.Fingerprint]; ok {
			return fmt.Errorf("findings[%d].fingerprint duplicates findings[%d]", i, prev)
		}
		seen[entry.Fingerprint] = i
	}
	return nil
}

// ValidateSuppressions checks semantic invariants on an already-decoded suppressions file.
func ValidateSuppressions(doc *SuppressionsFile) error {
	if doc == nil {
		return fmt.Errorf("suppressions is nil")
	}
	if err := checkBaselineSchemaVersion(doc.SchemaVersion); err != nil {
		return err
	}
	seen := make(map[string]int, len(doc.Suppressions))
	for i, entry := range doc.Suppressions {
		if err := validateSuppressionEntry(i, entry); err != nil {
			return err
		}
		if prev, ok := seen[entry.Fingerprint]; ok {
			return fmt.Errorf("suppressions[%d].fingerprint duplicates suppressions[%d]", i, prev)
		}
		seen[entry.Fingerprint] = i
	}
	return nil
}

func validateBaselineEntry(i int, entry BaselineEntry) error {
	prefix := fmt.Sprintf("findings[%d]", i)
	if err := validateFingerprint(prefix+".fingerprint", entry.Fingerprint); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(prefix+".rule_id", entry.RuleID, MaxLenRuleID); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(prefix+".tool", entry.Tool, MaxLenToolName); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(prefix+".path", entry.Path, MaxLenFindingPath); err != nil {
		return err
	}
	if err := kpreceipt.ValidateRepoRelativeLocationPath(entry.Path); err != nil {
		return fmt.Errorf("%s.path: %w", prefix, err)
	}
	if entry.Note != "" {
		if len(entry.Note) > MaxLenBaselineNote {
			return fmt.Errorf("%s.note exceeds max length %d", prefix, MaxLenBaselineNote)
		}
	}
	return nil
}

func validateSuppressionEntry(i int, entry SuppressionEntry) error {
	prefix := fmt.Sprintf("suppressions[%d]", i)
	if err := validateFingerprint(prefix+".fingerprint", entry.Fingerprint); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(prefix+".reason", entry.Reason, MaxLenSuppressionWhy); err != nil {
		return err
	}
	if err := requireNonEmptyBounded(prefix+".owner", entry.Owner, MaxLenSuppressionOwn); err != nil {
		return err
	}
	if strings.TrimSpace(entry.ExpiresAt) == "" {
		return fmt.Errorf("%s.expires_at is required", prefix)
	}
	if err := validateRFC3339UTC(entry.ExpiresAt); err != nil {
		return fmt.Errorf("%s.expires_at: %w", prefix, err)
	}
	return nil
}

func validateFingerprint(field, fp string) error {
	if !fingerprintSHA256RE.MatchString(fp) {
		return fmt.Errorf("%s must be 64-char lowercase sha256 hex", field)
	}
	return nil
}

func requireNonEmptyBounded(field, val string, max int) error {
	val = strings.TrimSpace(val)
	if val == "" {
		return fmt.Errorf("%s must be non-empty", field)
	}
	if len(val) > max {
		return fmt.Errorf("%s exceeds max length %d", field, max)
	}
	return nil
}

func parseRFC3339UTC(raw string) (time.Time, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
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
		return time.Time{}, fmt.Errorf("must be RFC3339 UTC with Z suffix")
	}
	return t, nil
}

func validateRFC3339UTC(raw string) error {
	_, err := parseRFC3339UTC(raw)
	return err
}
