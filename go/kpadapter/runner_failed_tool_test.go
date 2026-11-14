package kpadapter

import (
	"context"
	"errors"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_AdapterError_RecordsFailedWithVersionAndReason(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Coverage: kpreceipt.CoverageFailed}, errors.New("early failure")
				},
			},
		},
		Resolve: mapResolver{"semgrep": "/bin/semgrep"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      testPlanSemgrepOnly(),
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if strings.TrimSpace(out.Tools[0].Version) == "" {
		t.Fatal("version required for failed tool")
	}
	if !strings.Contains(out.Tools[0].CoverageReason, "early failure") {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", out.Verdict())
	}
}

func TestSemgrepAdapter_NoRulesDir_CoverageReasonMentionsOfflineBundle(t *testing.T) {
	root := t.TempDir()
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		t.Fatal("must not exec without rules")
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), "/bin/semgrep")
	if err == nil {
		t.Fatal("expected rules error")
	}
	if res.Coverage != kpreceipt.CoverageNotConfigured {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
	reason := res.CoverageReason
	if !strings.Contains(reason, "--offline-bundle") || !strings.Contains(reason, "MANIFEST.sha256") {
		t.Fatalf("reason %q", reason)
	}
	if strings.Contains(reason, "rules/") {
		t.Fatalf("reason must not offer target rules/ as a path: %q", reason)
	}
}
