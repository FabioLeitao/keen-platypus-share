package kpadapter

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

type fakeAdapter struct {
	name string
	run  func(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error)
}

func (f *fakeAdapter) Name() string { return f.name }

func (f *fakeAdapter) Run(ctx context.Context, root string, entry kpinventory.ToolPlanEntry, binPath string) (Result, error) {
	return f.run(ctx, root, entry, binPath)
}

func sampleFinding(tool string) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         "TEST.RULE",
		Tool:           tool,
		Location:       kpreceipt.Location{Path: "main.go", StartLine: 1, EndLine: 1, SnapshotSHA: testHeadSHA},
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
	}
}

const (
	testBaseSHA = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
	testHeadSHA = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
	testInstr   = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
)

func testSnapshot() Snapshot {
	return Snapshot{
		Repo:               "DataBoar/example",
		Mission:            kpinventory.MissionCodeSecurity,
		BaseSHA:            testBaseSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "diff",
		InstructionsDigest: testInstr,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
}

func testInventory() kpinventory.Document {
	return kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: "1111111111111111111111111111111111111111111111111111111111111111",
	}
}

func testPlanSemgrepOnly() []kpinventory.ToolPlanEntry {
	return []kpinventory.ToolPlanEntry{{
		Adapter:   "semgrep",
		SignalIDs: []string{"lang.go"},
		Coverage:  kpinventory.PlanCoverageNotInstalled,
	}}
}

func TestAdapter_Success_RecordsCompletedFindings(t *testing.T) {
	resolver := mapResolver{"semgrep": "/opt/bin/semgrep"}
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(_ context.Context, _ string, _ kpinventory.ToolPlanEntry, _ string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
						Version:  "1.0.0",
						Findings: []kpreceipt.Finding{sampleFinding("semgrep")},
					}, nil
				},
			},
		},
		Resolve: resolver,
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
	if len(out.Findings) != 1 {
		t.Fatalf("findings: %d", len(out.Findings))
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Verdict() != kpreceipt.VerdictFindings {
		t.Fatalf("verdict %q", out.Verdict())
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestAdapter_Absent_NotInstalledZeroFindings(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{name: "semgrep", run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
				t.Fatal("must not run when binary absent")
				return Result{}, nil
			}},
		},
		Resolve: mapResolver{},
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
	if len(out.Findings) != 0 {
		t.Fatalf("findings: %v", out.Findings)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", out.Verdict())
	}
}

func TestAdapter_SemgrepFailed_NoFindings(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageFailed,
						Version:  "1.0.0",
						Findings: []kpreceipt.Finding{sampleFinding("semgrep")},
					}, nil
				},
			},
		},
		Resolve: mapResolver{"semgrep": "/opt/bin/semgrep"},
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
	if len(out.Findings) != 0 {
		t.Fatalf("failed adapter must not contribute findings, got %d", len(out.Findings))
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", out.Verdict())
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestAdapter_NotApplicable_NoSpawn(t *testing.T) {
	spawned := false
	runner := Runner{
		Adapters: map[string]Adapter{
			"gitleaks": &fakeAdapter{
				name: "gitleaks",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					spawned = true
					return Result{Coverage: kpreceipt.CoverageCompleted, Version: "1"}, nil
				},
			},
		},
		Resolve: mapResolver{"gitleaks": "/opt/bin/gitleaks"},
	}
	plan := []kpinventory.ToolPlanEntry{{
		Adapter:   "gitleaks",
		SignalIDs: nil,
		Coverage:  kpinventory.PlanCoverageNotApplicable,
	}}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      plan,
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("not_applicable must not spawn adapter")
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
}

func TestRunner_ApplicableToolFailed_IncompleteVerdict(t *testing.T) {
	plan := []kpinventory.ToolPlanEntry{
		{Adapter: "semgrep", SignalIDs: []string{"lang.go"}},
		{Adapter: "gitleaks", SignalIDs: nil},
	}
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Coverage: kpreceipt.CoverageFailed, Version: "1.0.0"}, nil
				},
			},
		},
		Resolve: mapResolver{"semgrep": "/opt/bin/semgrep"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      plan,
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", out.Verdict())
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(out.SchemaVersion, "1.") {
		t.Fatalf("schema_version %q", out.SchemaVersion)
	}
	if out.InventoryDigest != testInventory().DigestTreeSignals {
		t.Fatalf("inventory_digest %q", out.InventoryDigest)
	}
	if out.Tools[0].SignalIDs[0] != "lang.go" {
		t.Fatalf("signal_ids %v", out.Tools[0].SignalIDs)
	}
}

func TestRunner_RunError_MarksFailed(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Version: "1.0.0"}, errors.New("timeout")
				},
			},
		},
		Resolve: mapResolver{"semgrep": "/opt/bin/semgrep"},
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
}

func TestRunner_DefaultTimeout(t *testing.T) {
	if DefaultAdapterTimeout <= 0 {
		t.Fatal("DefaultAdapterTimeout must be positive")
	}
	if DefaultAdapterTimeout < time.Minute {
		t.Fatalf("unexpected timeout %v", DefaultAdapterTimeout)
	}
}
