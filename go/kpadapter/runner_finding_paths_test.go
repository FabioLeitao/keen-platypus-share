package kpadapter

import (
	"context"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_normalizeFindingPaths_absoluteInRoot(t *testing.T) {
	root := t.TempDir()
	abs := filepath.Join(root, "src", "app.go")
	runner := runnerWithFakeFindings([]kpreceipt.Finding{{
		RuleID:         "RULE.A",
		Tool:           "probe",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        abs,
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: testHeadSHA,
		},
	}})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: "probe", SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q reason %q", out.Tools[0].Coverage, out.Tools[0].CoverageReason)
	}
	if len(out.Findings) != 1 || out.Findings[0].Location.Path != "src/app.go" {
		t.Fatalf("findings %v", out.Findings)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_normalizeFindingPaths_dotDot_failed(t *testing.T) {
	root := t.TempDir()
	runner := runnerWithFakeFindings([]kpreceipt.Finding{{
		RuleID:         "RULE.B",
		Tool:           "probe",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        "../evil.sh",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: testHeadSHA,
		},
	}})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: "probe", SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if !strings.Contains(out.Tools[0].CoverageReason, "invalid location path") {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if len(out.Findings) != 0 {
		t.Fatalf("findings %d", len(out.Findings))
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_normalizeFindingPaths_absoluteOutside_failed(t *testing.T) {
	root := t.TempDir()
	runner := runnerWithFakeFindings([]kpreceipt.Finding{{
		RuleID:         "RULE.C",
		Tool:           "probe",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        "/etc/hosts",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: testHeadSHA,
		},
	}})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: "probe", SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if len(out.Findings) != 0 {
		t.Fatalf("findings %d", len(out.Findings))
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func runnerWithFakeFindings(findings []kpreceipt.Finding) Runner {
	return Runner{
		Adapters: map[string]Adapter{
			"probe": &fakeAdapter{
				name: "probe",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
						Version:  "1.0.0",
						Findings: findings,
					}, nil
				},
			},
		},
		Resolve: mapResolver{"probe": "/opt/bin/probe"},
	}
}
