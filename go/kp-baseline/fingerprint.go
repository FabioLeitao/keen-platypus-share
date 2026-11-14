package kpbaseline

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"path"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// fingerprintSep separates tool, rule_id, and path in the canonical preimage (ASCII unit separator).
const fingerprintSep = "\x1f"

// FingerprintFinding returns a stable SHA-256 hex fingerprint for a normalized finding.
// It uses tool, rule_id, and normalized repo-relative path only (not line numbers or snapshot_sha).
//
// Limitation (v1): two distinct symbols at the same path with the same rule id collide.
// Prefer tool-specific stable sub-keys in a future minor version when adapters provide them.
func FingerprintFinding(f kpreceipt.Finding) (string, error) {
	tool := strings.TrimSpace(f.Tool)
	if tool == "" {
		return "", fmt.Errorf("tool must be non-empty")
	}
	ruleID := strings.TrimSpace(f.RuleID)
	if ruleID == "" {
		return "", fmt.Errorf("rule_id must be non-empty")
	}
	normPath, err := NormalizeFindingPath(f.Location.Path)
	if err != nil {
		return "", err
	}
	preimage := tool + fingerprintSep + ruleID + fingerprintSep + normPath
	sum := sha256.Sum256([]byte(preimage))
	return hex.EncodeToString(sum[:]), nil
}

// NormalizeFindingPath applies repo-relative path normalization for fingerprinting.
// Backslashes become forward slashes; leading ./ is removed via path.Clean. Path casing is preserved.
func NormalizeFindingPath(raw string) (string, error) {
	if strings.TrimSpace(raw) == "" {
		return "", fmt.Errorf("path must be non-empty")
	}
	s := strings.ReplaceAll(raw, "\\", "/")
	s = path.Clean(s)
	if err := kpreceipt.ValidateRepoRelativeLocationPath(s); err != nil {
		return "", fmt.Errorf("path: %w", err)
	}
	return s, nil
}
