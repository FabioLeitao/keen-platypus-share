package kpreceipt

import "testing"

func TestFindingAffectsVerdict_syntheticRuleIDExcluded(t *testing.T) {
	f := Finding{
		RuleID:         "boar/LGPD_CPF.synthetic",
		Tool:           PrivacyAdapterToolName,
		CandidateState: CandidateSuspected,
	}
	if FindingAffectsVerdict(f) {
		t.Fatal("declared-synthetic rule_id must not affect verdict")
	}
}

func TestFindingAffectsVerdict_nonPrivacyToolSyntheticSuffixStillGates(t *testing.T) {
	f := Finding{
		RuleID:         "x.synthetic",
		Tool:           "semgrep",
		CandidateState: CandidateSuspected,
	}
	if !FindingAffectsVerdict(f) {
		t.Fatal("non-privacy .synthetic rule_id must still affect verdict")
	}
}

func TestFindingAffectsVerdict_dataBoarNonBoarPrefixSyntheticStillGates(t *testing.T) {
	f := Finding{
		RuleID:         "custom/EMAIL.synthetic",
		Tool:           PrivacyAdapterToolName,
		CandidateState: CandidateSuspected,
	}
	if !FindingAffectsVerdict(f) {
		t.Fatal("data-boar finding without boar/ prefix must still gate")
	}
}

func TestProbe_syntheticOnlyFindingYieldsCleanVerdict(t *testing.T) {
	receipt := &RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            stringsRepeat64("a"),
		HeadSHA:            stringsRepeat64("a"),
		Scope:              "diff",
		InstructionsDigest: stringsRepeat64("b"),
		Tools: []ToolRecord{{
			Name:     "data-boar",
			Coverage: CoverageCompleted,
		}},
		Egress: EgressRecord{State: EgressLocalOnly},
		Timings: Timings{
			StartedAt:  "2026-09-26T00:00:00Z",
			FinishedAt: "2026-09-26T00:00:01Z",
		},
		Findings: []Finding{{
			RuleID:         "boar/EMAIL.synthetic",
			Tool:           "data-boar",
			CandidateState: CandidateSuspected,
			Location:       Location{Path: "testdata/x.csv", StartLine: 1, EndLine: 1, SnapshotSHA: stringsRepeat64("c")},
		}},
	}
	if len(receipt.ActiveFindings()) != 0 {
		t.Fatalf("ActiveFindings: got %d want 0", len(receipt.ActiveFindings()))
	}
	if receipt.Verdict() != VerdictClean {
		t.Fatalf("verdict %q want clean", receipt.Verdict())
	}
}

func stringsRepeat64(ch string) string {
	if len(ch) != 1 {
		panic("single char")
	}
	b := make([]byte, 64)
	for i := range b {
		b[i] = ch[0]
	}
	return string(b)
}
