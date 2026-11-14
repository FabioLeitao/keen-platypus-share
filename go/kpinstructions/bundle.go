package kpinstructions

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"sort"
)

const (
	// AgentsMDAbsent marks missing AGENTS.md in the bundle.
	AgentsMDAbsent = "kp-instructions:agents-md:absent"
	// MatrixCodeSecurityPrePR is the matrix slot for kp-code-security (no phased JSON).
	MatrixCodeSecurityPrePR = "kp-instructions-matrix:code-security-pre-pr"
)

// OperatorFlags are CLI knobs that change mission behavior (canonical JSON member).
type OperatorFlags struct {
	BaseRef                     string `json:"base_ref,omitempty"`
	DevTrustWorkingTreeManifest bool   `json:"dev_trust_working_tree_manifest,omitempty"`
	ValidateCandidates          bool   `json:"validate_candidates,omitempty"`
	Scope                       string `json:"scope,omitempty"`
	Egress                      string `json:"egress,omitempty"`
}

// Bundle is the full instruction stack digested into instructions_digest (#241).
type Bundle struct {
	AgentsMD       []byte
	MatrixTemplate []byte
	RepoPolicy     []byte
	OperatorFlags  OperatorFlags
}

// Digest returns lowercase SHA-256 hex over length-prefixed members.
func (b Bundle) Digest() string {
	h := sha256.New()
	writeMember(h, "agents_md", b.AgentsMD)
	writeMember(h, "matrix_template", b.MatrixTemplate)
	writeMember(h, "repo_policy", b.RepoPolicy)
	flags, err := CanonicalOperatorFlagsJSON(b.OperatorFlags)
	if err != nil {
		panic(err)
	}
	writeMember(h, "operator_flags", flags)
	return hex.EncodeToString(h.Sum(nil))
}

func writeMember(h interface {
	Write([]byte) (int, error)
}, label string, data []byte) {
	_, _ = h.Write([]byte(label))
	_, _ = h.Write([]byte{0})
	var lenbuf [4]byte
	binary.BigEndian.PutUint32(lenbuf[:], uint32(len(data))) //#nosec G115 -- hash domain-separation length prefix; bundle content bounded (<<4GiB), never overflows uint32
	_, _ = h.Write(lenbuf[:])
	if len(data) > 0 {
		_, _ = h.Write(data)
	}
}

// CanonicalOperatorFlagsJSON encodes flags with sorted keys (order-independent).
func CanonicalOperatorFlagsJSON(f OperatorFlags) ([]byte, error) {
	m := operatorFlagsMap(f)
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make(map[string]any, len(m))
	for _, k := range keys {
		out[k] = m[k]
	}
	return json.Marshal(out)
}

func operatorFlagsMap(f OperatorFlags) map[string]any {
	m := make(map[string]any)
	if f.BaseRef != "" {
		m["base_ref"] = f.BaseRef
	}
	if f.DevTrustWorkingTreeManifest {
		m["dev_trust_working_tree_manifest"] = true
	}
	if f.ValidateCandidates {
		m["validate_candidates"] = true
	}
	if f.Scope != "" {
		m["scope"] = f.Scope
	}
	if f.Egress != "" {
		m["egress"] = f.Egress
	}
	return m
}
