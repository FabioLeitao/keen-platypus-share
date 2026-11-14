package kppolicy

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kpgit"
)

const (
	DefaultRelPath       = ".kp/code-security/policy.json"
	schemaVersionCurrent = "1"
)

// Mode controls whether findings block process exit (#236).
const (
	ModeAdvisory = "advisory"
	ModeGate     = "gate"
)

// GateConfig holds gate thresholds (required when mode is gate).
type GateConfig struct {
	MaxActiveFindings int `json:"max_active_findings"`
}

// Policy is the per-repository code-security policy (#236, trust paths #234).
type Policy struct {
	SchemaVersion      string
	Mode               string
	BaselinePath       string
	SuppressionsPath   string
	MaxSuppressionDays int
	Gate               *GateConfig
	InstructionsDigest string
	FromFile           bool
}

type policyDocument struct {
	SchemaVersion      string      `json:"schema_version"`
	Mode               string      `json:"mode"`
	BaselinePath       string      `json:"baseline_path"`
	SuppressionsPath   string      `json:"suppressions_path"`
	MaxSuppressionDays *int        `json:"max_suppression_days"`
	Gate               *GateConfig `json:"gate"`
}

// Default returns advisory policy with standard #234 paths when no policy file exists.
func Default() Policy {
	return Policy{
		SchemaVersion:      schemaVersionCurrent,
		Mode:               ModeAdvisory,
		BaselinePath:       kpbaseline.DefaultBaselineRelPath,
		SuppressionsPath:   kpbaseline.DefaultSuppressionsRelPath,
		MaxSuppressionDays: kpbaseline.DefaultMaxSuppressionDays,
		Gate:               nil,
		InstructionsDigest: defaultInstructionsDigest(),
		FromFile:           false,
	}
}

// AbsentPolicyMarker is the repo_policy member when policy.json is missing (#241).
const AbsentPolicyMarker = "kp-repo-policy:absent"

func defaultInstructionsDigest() string {
	return hex.EncodeToString(sha256Sum([]byte(AbsentPolicyMarker)))
}

// FilePresent reports whether repoRoot/.kp/code-security/policy.json exists.
func FilePresent(repoRoot string) bool {
	path := filepath.Join(repoRoot, DefaultRelPath)
	_, err := os.Stat(path)
	return err == nil
}

// LoadAtRef reads policy from the trusted git ref (#271-B). Missing file → Default().
func LoadAtRef(repoRoot, ref string) (Policy, error) {
	data, err := kpgit.ReadFileAtRef(repoRoot, ref, DefaultRelPath)
	if errors.Is(err, os.ErrNotExist) {
		return Default(), nil
	}
	if err != nil {
		return Policy{}, err
	}
	p, err := Parse(data)
	if err != nil {
		return Policy{}, fmt.Errorf("%s: %w", DefaultRelPath, err)
	}
	p.InstructionsDigest = DigestOfBytes(data)
	p.FromFile = true
	return p, nil
}

// Load reads policy from repoRoot/.kp/code-security/policy.json (missing file → Default).
func Load(repoRoot string) (Policy, error) {
	path := filepath.Join(repoRoot, DefaultRelPath)
	data, err := os.ReadFile(path) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return Default(), nil
		}
		return Policy{}, err
	}
	p, err := Parse(data)
	if err != nil {
		return Policy{}, fmt.Errorf("%s: %w", DefaultRelPath, err)
	}
	p.InstructionsDigest = DigestOfBytes(data)
	p.FromFile = true
	return p, nil
}

// DigestOfBytes is the stable instructions_digest input for a policy file body (#236).
func DigestOfBytes(data []byte) string {
	return hex.EncodeToString(sha256Sum(data))
}

// Parse decodes policy JSON bytes with unknown-field rejection.
func Parse(data []byte) (Policy, error) {
	var doc policyDocument
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&doc); err != nil {
		return Policy{}, err
	}
	if err := checkPolicySchemaVersion(doc.SchemaVersion); err != nil {
		return Policy{}, err
	}
	p := Policy{
		SchemaVersion:    strings.TrimSpace(doc.SchemaVersion),
		Mode:             strings.TrimSpace(doc.Mode),
		BaselinePath:     strings.TrimSpace(doc.BaselinePath),
		SuppressionsPath: strings.TrimSpace(doc.SuppressionsPath),
		Gate:             doc.Gate,
	}
	if doc.MaxSuppressionDays == nil {
		p.MaxSuppressionDays = kpbaseline.DefaultMaxSuppressionDays
	} else {
		p.MaxSuppressionDays = *doc.MaxSuppressionDays
	}
	if p.Mode == "" {
		p.Mode = ModeAdvisory
	}
	if p.BaselinePath == "" {
		p.BaselinePath = kpbaseline.DefaultBaselineRelPath
	}
	if p.SuppressionsPath == "" {
		p.SuppressionsPath = kpbaseline.DefaultSuppressionsRelPath
	}
	return validate(p)
}

func validate(p Policy) (Policy, error) {
	switch p.Mode {
	case ModeAdvisory, ModeGate:
	default:
		return Policy{}, fmt.Errorf("mode must be %q or %q", ModeAdvisory, ModeGate)
	}
	if p.Mode == ModeAdvisory {
		if p.Gate != nil {
			return Policy{}, fmt.Errorf("advisory mode must not include gate.max_active_findings")
		}
	}
	if p.Mode == ModeGate {
		if p.Gate == nil {
			return Policy{}, fmt.Errorf("gate mode requires gate.max_active_findings")
		}
		if p.Gate.MaxActiveFindings < 0 {
			return Policy{}, fmt.Errorf("gate.max_active_findings must be >= 0")
		}
	}
	if p.BaselinePath == "" || p.SuppressionsPath == "" {
		return Policy{}, fmt.Errorf("baseline_path and suppressions_path are required")
	}
	if p.MaxSuppressionDays < kpbaseline.MinMaxSuppressionDays || p.MaxSuppressionDays > kpbaseline.MaxMaxSuppressionDays {
		return Policy{}, fmt.Errorf("max_suppression_days must be between %d and %d", kpbaseline.MinMaxSuppressionDays, kpbaseline.MaxMaxSuppressionDays)
	}
	return p, nil
}

func sha256Sum(b []byte) []byte {
	h := sha256.Sum256(b)
	return h[:]
}
