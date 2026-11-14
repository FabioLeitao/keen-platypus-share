package kpadapter

import (
	"context"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_completedWithoutVersion_probeFails_recordsFailedNotUnknown(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"probe": &fakeAdapter{
				name: "probe",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
						Findings: []kpreceipt.Finding{sampleFinding("probe")},
					}, nil
				},
			},
		},
		Resolve: mapResolver{"probe": "/bin/false"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: "probe", SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q version %q", out.Tools[0].Coverage, out.Tools[0].Version)
	}
	if out.Tools[0].Version != "unknown" {
		t.Fatalf("failed tool may use unknown version, got %q", out.Tools[0].Version)
	}
	if !strings.Contains(out.Tools[0].CoverageReason, "version probe failed") {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if len(out.Findings) != 0 {
		t.Fatalf("findings %d", len(out.Findings))
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_completedWithAdapterVersion_unchanged(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"probe": &fakeAdapter{
				name: "probe",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
						Version:  "adapter-9.9.9",
						Findings: []kpreceipt.Finding{sampleFinding("probe")},
					}, nil
				},
			},
		},
		Resolve: mapResolver{"probe": "/bin/false"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{{Adapter: "probe", SignalIDs: []string{"sig"}}},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Tools[0].Version != "adapter-9.9.9" {
		t.Fatalf("version %q", out.Tools[0].Version)
	}
	if len(out.Findings) != 1 {
		t.Fatalf("findings %d", len(out.Findings))
	}
}
