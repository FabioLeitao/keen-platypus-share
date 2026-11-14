package kpinstructions

import (
	"os"
	"path/filepath"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
)

// ReadAgentsMD reads AGENTS.md from instructionsRoot or returns the absent marker.
func ReadAgentsMD(instructionsRoot string) []byte {
	if instructionsRoot == "" {
		return []byte(AgentsMDAbsent)
	}
	path := filepath.Join(instructionsRoot, "AGENTS.md")
	data, err := os.ReadFile(path) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		return []byte(AgentsMDAbsent)
	}
	return data
}

// ReadMatrixFile reads a phased matrix JSON template from repoDir.
func ReadMatrixFile(repoDir, rel string) ([]byte, error) {
	return os.ReadFile(filepath.Join(repoDir, rel)) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
}

// RepoPolicyBytes returns policy file bytes or the absent sentinel (#241).
func RepoPolicyBytes(repoRoot string, policy kppolicy.Policy) ([]byte, error) {
	if !policy.FromFile {
		return []byte(kppolicy.AbsentPolicyMarker), nil
	}
	return os.ReadFile(filepath.Join(repoRoot, kppolicy.DefaultRelPath)) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
}

// ForCodeSecurityRun builds the bundle for kp-code-security.
func ForCodeSecurityRun(instructionsRoot, repoRoot, baseRef string, devWT, validateCandidates bool, policy kppolicy.Policy) (Bundle, error) {
	pol, err := RepoPolicyBytes(repoRoot, policy)
	if err != nil {
		return Bundle{}, err
	}
	return Bundle{
		AgentsMD:       ReadAgentsMD(instructionsRoot),
		MatrixTemplate: []byte(MatrixCodeSecurityPrePR),
		RepoPolicy:     pol,
		OperatorFlags: OperatorFlags{
			BaseRef:                     baseRef,
			DevTrustWorkingTreeManifest: devWT,
			ValidateCandidates:          validateCandidates,
		},
	}, nil
}

// ForPhasedBaseReceipt builds the bundle for kp-base-receipt (--base).
func ForPhasedBaseReceipt(instructionsRoot, repoDir, scope, egress string, policy kppolicy.Policy) (Bundle, error) {
	matrix, err := ReadMatrixFile(repoDir, filepath.Join("templates", "kp-review-phased", "base.json"))
	if err != nil {
		return Bundle{}, err
	}
	pol, err := RepoPolicyBytes(repoDir, policy)
	if err != nil {
		return Bundle{}, err
	}
	return Bundle{
		AgentsMD:       ReadAgentsMD(instructionsRoot),
		MatrixTemplate: matrix,
		RepoPolicy:     pol,
		OperatorFlags: OperatorFlags{
			Scope:  scope,
			Egress: egress,
		},
	}, nil
}
