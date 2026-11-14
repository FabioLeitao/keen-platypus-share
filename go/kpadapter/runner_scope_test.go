package kpadapter

import (
	"context"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func deletedSecretFinding(path string) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         "github-pat",
		Tool:           GitleaksToolName,
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location:       kpreceipt.Location{Path: path, StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
	}
}

func runnerWithAdapterFindings(adapter string, findings []kpreceipt.Finding) Runner {
	return Runner{
		Adapters: map[string]Adapter{
			adapter: &fakeAdapter{
				name: adapter,
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
						Version:  "1.0.0",
						Findings: findings,
					}, nil
				},
			},
		},
		Resolve: mapResolver{adapter: "/opt/bin/" + adapter},
	}
}

func TestRunner_scanScope_gitleaksKeepsPathNotInWorkingTreeSet(t *testing.T) {
	scope := kpinventory.ScanScopeFromPaths(kpinventory.ScanRuleGitTrackedUntracked, []string{"main.py"})
	runner := runnerWithAdapterFindings(GitleaksToolName, []kpreceipt.Finding{deletedSecretFinding("leaked.py")})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      t.TempDir(),
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: GitleaksToolName, SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
		ScanScope: scope,
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q reason %q", out.Tools[0].Coverage, out.Tools[0].CoverageReason)
	}
	if len(out.Findings) != 1 || out.Findings[0].Location.Path != "leaked.py" {
		t.Fatalf("findings %v", out.Findings)
	}
}

func TestRunner_scanScope_banditDropsPathNotInWorkingTreeSet(t *testing.T) {
	scope := kpinventory.ScanScopeFromPaths(kpinventory.ScanRuleGitTrackedUntracked, []string{"main.py"})
	f := deletedSecretFinding("leaked.py")
	f.Tool = BanditToolName
	runner := runnerWithAdapterFindings(BanditToolName, []kpreceipt.Finding{f})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      t.TempDir(),
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: BanditToolName, SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
		ScanScope: scope,
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if len(out.Findings) != 0 {
		t.Fatalf("bandit finding outside scope must drop: %v", out.Findings)
	}
}

func TestRunner_dropsFindingsOutsideScanScope(t *testing.T) {
	scope := kpinventory.ScanScopeFromPaths(kpinventory.ScanRuleGitTrackedUntracked, []string{"ok.py"})
	runner := runnerWithAdapterFindings(BanditToolName, []kpreceipt.Finding{
		{
			RuleID:         "B001",
			Tool:           BanditToolName,
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location:       kpreceipt.Location{Path: "ok.py", StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
		},
		{
			RuleID:         "B002",
			Tool:           BanditToolName,
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location:       kpreceipt.Location{Path: ".venv/bad.py", StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
		},
	})
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      t.TempDir(),
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: BanditToolName, SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
		ScanScope: scope,
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(out.Findings) != 1 || out.Findings[0].Location.Path != "ok.py" {
		t.Fatalf("findings %v", out.Findings)
	}
}
