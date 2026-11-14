// Package kpbaseline validates code-security baseline and suppression JSON stored
// in the scanned repository (default paths: .kp/code-security/baseline.json and
// .kp/code-security/suppressions.json).
//
// This is unrelated to phased PR review round-trip body comparison
// (CompareBaselineReport in fpc/common/kpreviewphased.pas, issue #212).
//
// Finding fingerprints (FingerprintFinding) key on tool, rule_id, and normalized
// repo-relative path so line shifts do not change identity. v1 may merge two
// distinct symbols that share the same rule id and path; see fingerprint.go.
package kpbaseline
