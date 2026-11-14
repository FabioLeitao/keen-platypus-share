package kpcodesecurity

import (
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestExit_incompleteNeverOK(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.2",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       testHeadSHA,
		HeadSHA:       testHeadSHA,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:     "semgrep",
			Coverage: kpreceipt.CoverageFailed,
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
	if got := ExitCode(receipt, kppolicy.Default()); got != ExitIncomplete {
		t.Fatalf("incomplete exit %d want %d", got, ExitIncomplete)
	}
}

func TestExit_notConfiguredIs5(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.6",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       testHeadSHA,
		HeadSHA:       testHeadSHA,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:           "semgrep",
			Coverage:       kpreceipt.CoverageNotConfigured,
			CoverageReason: "pass --offline-bundle",
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
	if got := ExitCode(receipt, kppolicy.Default()); got != ExitNotConfigured {
		t.Fatalf("not_configured exit %d want %d", got, ExitNotConfigured)
	}
}

func TestExit_notConfiguredPlusFailedStays4(t *testing.T) {
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.6",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       testHeadSHA,
		HeadSHA:       testHeadSHA,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{
			{Name: "semgrep", Coverage: kpreceipt.CoverageNotConfigured},
			{Name: "gitleaks", Coverage: kpreceipt.CoverageFailed, Version: "1.0.0"},
		},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
	if got := ExitCode(receipt, kppolicy.Default()); got != ExitIncomplete {
		t.Fatalf("mixed failure exit %d want %d", got, ExitIncomplete)
	}
}

func TestExit_advisoryFindingsOK(t *testing.T) {
	receipt := receiptWithActiveFindings(1)
	if ExitCode(receipt, kppolicy.Default()) != ExitOK {
		t.Fatal("advisory should not block on findings")
	}
}

func TestExit_gateExceedsThreshold(t *testing.T) {
	receipt := receiptWithActiveFindings(2)
	policy := kppolicy.Policy{
		Mode:             kppolicy.ModeGate,
		BaselinePath:     ".kp/code-security/baseline.json",
		SuppressionsPath: ".kp/code-security/suppressions.json",
		Gate:             &kppolicy.GateConfig{MaxActiveFindings: 1},
	}
	if ExitCode(receipt, policy) != ExitFindings {
		t.Fatal("gate should exit 1 when over threshold")
	}
}

func receiptWithActiveFindings(n int) *kpreceipt.RunReceipt {
	findings := make([]kpreceipt.Finding, 0, n)
	for i := 0; i < n; i++ {
		findings = append(findings, kpreceipt.Finding{
			RuleID:         "TEST.RULE",
			Tool:           "semgrep",
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location: kpreceipt.Location{
				Path:        "main.go",
				StartLine:   1,
				EndLine:     1,
				SnapshotSHA: testHeadSHA,
			},
		})
	}
	return &kpreceipt.RunReceipt{
		SchemaVersion: "1.2",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       testHeadSHA,
		HeadSHA:       testHeadSHA,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:     "semgrep",
			Coverage: kpreceipt.CoverageCompleted,
			Version:  "1.0.0",
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings: findings,
	}
}

const (
	testHeadSHA     = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	testInstrDigest = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
)
