package kpreceipt

import "strings"

// PrivacyAdapterToolName is the receipt tool id for the Data Boar privacy adapter (#235).
// Shared here so verdict gating can recognize declared-synthetic privacy hits without an import cycle.
const PrivacyAdapterToolName = "data-boar"

const syntheticRuleIDPrefix = "boar/"
const syntheticRuleIDSuffix = ".synthetic"

// FindingAffectsVerdict reports whether a stored finding should influence verdict / gate semantics.
// Dismissed findings and declared-synthetic privacy hits (data-boar, boar/*, *.synthetic) are stored
// for audit but excluded from ActiveFindings (#230 P14, #235 synthetic policy, #271 trust).
func FindingAffectsVerdict(f Finding) bool {
	if f.CandidateState == CandidateDismissed {
		return false
	}
	if isDeclaredSyntheticPrivacyFinding(f) {
		return false
	}
	return true
}

func isDeclaredSyntheticPrivacyFinding(f Finding) bool {
	return f.Tool == PrivacyAdapterToolName &&
		strings.HasPrefix(f.RuleID, syntheticRuleIDPrefix) &&
		strings.HasSuffix(f.RuleID, syntheticRuleIDSuffix)
}
