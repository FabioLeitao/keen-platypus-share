package kpprivacy

import (
	"bytes"
	"encoding/json"
	"fmt"
	"path/filepath"
	"slices"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// l1ContractVersions are the reviewed versions of the SDK metadata_manifest schema. data-boar pins
// 1.1.0 since 2026-12-10 (docs/sdk/metadata_manifest.pin.json); it only adds the optional
// co_columns to 1.0.0. Any other version is refused until someone reviews its schema.
var l1ContractVersions = []string{"1.0.0", "1.1.0"}

var l1ForbiddenFields = []string{"sample_value", "sample_content", "raw_sample", "value"}

type l1Manifest struct {
	ContractVersion string      `json:"contract_version"`
	Kind            string      `json:"kind"`
	Plane           string      `json:"plane"`
	Findings        []l1Finding `json:"findings"`
}

type l1Finding struct {
	FindingID   string  `json:"finding_id"`
	SourceType  string  `json:"source_type"`
	Pattern     string  `json:"pattern"`
	Location    *string `json:"location"`
	RawField    *string `json:"raw_field"`
	Sensitivity *string `json:"sensitivity"`
}

func findingsFromL1(raw []byte, repoRoot string, snapshotSHA string, syntheticGlobs []string) ([]kpreceipt.Finding, error) {
	if err := rejectL1ForbiddenFields(raw); err != nil {
		return nil, err
	}
	var doc l1Manifest
	if err := json.Unmarshal(raw, &doc); err != nil {
		return nil, fmt.Errorf("kp-privacy: l1 json: %w", err)
	}
	if doc.Kind != "metadata_manifest" || doc.Plane != "L1" {
		return nil, fmt.Errorf("kp-privacy: l1 kind/plane mismatch")
	}
	if !slices.Contains(l1ContractVersions, doc.ContractVersion) {
		return nil, fmt.Errorf("kp-privacy: l1 contract_version %q want one of %q", doc.ContractVersion, l1ContractVersions)
	}
	if snapshotSHA == "" {
		return nil, fmt.Errorf("kp-privacy: missing snapshot sha")
	}
	out := make([]kpreceipt.Finding, 0, len(doc.Findings))
	for _, row := range doc.Findings {
		if row.Pattern == "" {
			return nil, fmt.Errorf("kp-privacy: l1 finding missing pattern")
		}
		loc := ""
		if row.Location != nil {
			loc = *row.Location
		}
		rawField := ""
		if row.RawField != nil {
			rawField = *row.RawField
		}
		rel, err := repoRelativeLocation(repoRoot, loc, rawField)
		if err != nil {
			return nil, err
		}
		synthetic := pathMatchesSyntheticGlobs(rel, syntheticGlobs)
		ruleID := ruleIDForPattern(row.Pattern, synthetic)
		sev := "medium"
		if row.Sensitivity != nil && strings.TrimSpace(*row.Sensitivity) != "" {
			sev = strings.ToLower(strings.TrimSpace(*row.Sensitivity))
		}
		startLine := 1
		endLine := 1
		out = append(out, kpreceipt.Finding{
			RuleID: ruleID,
			Tool:   ToolName,
			Location: kpreceipt.Location{
				Path:        rel,
				StartLine:   startLine,
				EndLine:     endLine,
				SnapshotSHA: snapshotSHA,
			},
			ToolSeverity:   sev,
			CandidateState: kpreceipt.CandidateSuspected,
		})
	}
	return out, nil
}

func ruleIDForPattern(pattern string, synthetic bool) string {
	pattern = strings.TrimSpace(pattern)
	id := "boar/" + pattern
	if synthetic {
		id += ".synthetic"
	}
	return id
}

func repoRelativeLocation(repoRoot, location, rawField string) (string, error) {
	loc := strings.TrimSpace(location)
	if loc == "" {
		loc = strings.TrimSpace(rawField)
	}
	if loc == "" {
		return "", fmt.Errorf("kp-privacy: l1 finding missing location")
	}
	repoRoot, err := filepath.Abs(repoRoot)
	if err != nil {
		return "", err
	}
	repoRoot = filepath.Clean(repoRoot)
	if filepath.IsAbs(loc) {
		abs := filepath.Clean(loc)
		rel, err := filepath.Rel(repoRoot, abs)
		if err != nil {
			return "", err
		}
		loc = rel
	}
	loc = filepath.ToSlash(loc)
	loc = strings.TrimPrefix(loc, "./")
	if err := kpreceipt.ValidateRepoRelativeLocationPath(loc); err != nil {
		return "", fmt.Errorf("kp-privacy: l1 location %q not under repo root: %w", location, err)
	}
	loc = filepath.ToSlash(filepath.Clean(loc))
	return loc, nil
}

func rejectL1ForbiddenFields(raw []byte) error {
	raw = bytes.TrimSpace(raw)
	if len(raw) == 0 {
		return fmt.Errorf("kp-privacy: l1 json: unexpected end of JSON input")
	}
	switch raw[0] {
	case '{':
		var obj map[string]json.RawMessage
		if err := json.Unmarshal(raw, &obj); err != nil {
			return fmt.Errorf("kp-privacy: l1 json: %w", err)
		}
		for key, child := range obj {
			if isForbiddenL1Key(key) {
				return fmt.Errorf("kp-privacy: l1 contains forbidden raw-value field")
			}
			if err := rejectL1ForbiddenFields(child); err != nil {
				return err
			}
		}
		return nil
	case '[':
		var arr []json.RawMessage
		if err := json.Unmarshal(raw, &arr); err != nil {
			return fmt.Errorf("kp-privacy: l1 json: %w", err)
		}
		for _, child := range arr {
			if err := rejectL1ForbiddenFields(child); err != nil {
				return err
			}
		}
		return nil
	default:
		if !json.Valid(raw) {
			return fmt.Errorf("kp-privacy: l1 json: invalid character")
		}
		return nil
	}
}

func isForbiddenL1Key(key string) bool {
	for _, forbidden := range l1ForbiddenFields {
		if key == forbidden {
			return true
		}
	}
	return false
}
