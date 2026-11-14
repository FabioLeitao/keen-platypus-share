package kpadapter

import (
	"context"
	"os"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestToolVersion_SanitizesBanner(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	extra := testHelperExtraEnv("version_banner")
	execFn := toolExecOrDefault(nil, extra)
	got := toolVersion(context.Background(), os.Args[0], []string{"-test.run=^" + t.Name() + "$"}, execFn, extra)
	if got != "1.2.3" {
		t.Fatalf("version %q", got)
	}
	if err := kpreceipt.ValidateRunReceipt(minimalReceiptForVersion(got)); err != nil {
		t.Fatal(err)
	}
}

func minimalReceiptForVersion(version string) *kpreceipt.RunReceipt {
	return &kpreceipt.RunReceipt{
		SchemaVersion:      "1.2",
		Mission:            "code-security",
		Repo:               "org/repo",
		BaseSHA:            testBaseSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "diff",
		InstructionsDigest: testInstr,
		Tools: []kpreceipt.ToolRecord{{
			Name:      "probe",
			Coverage:  kpreceipt.CoverageCompleted,
			Version:   version,
			SignalIDs: []string{"lang.go"},
		}},
		Egress: kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
		Findings: []kpreceipt.Finding{},
	}
}

func TestSanitizeToolVersionBanner_EmptyBecomesUnknown(t *testing.T) {
	if sanitizeToolVersionBanner("\x1b[31m\x1b[0m") != "" {
		t.Fatal("expected empty after sanitize")
	}
}
