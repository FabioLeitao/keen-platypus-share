package kpadapter

import (
	"context"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_failedWithoutReason_getsDefaultDiagnostic(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"probe": &fakeAdapter{
				name: "probe",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Coverage: kpreceipt.CoverageFailed, Version: "1.0.0"}, nil
				},
			},
		},
		Resolve: mapResolver{"probe": "/bin/true"},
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
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if !strings.Contains(out.Tools[0].CoverageReason, "no diagnostic captured") {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_failedWithSpecificReason_keepsReason(t *testing.T) {
	const custom = "scanner timeout before JSON"
	runner := Runner{
		Adapters: map[string]Adapter{
			"probe": &fakeAdapter{
				name: "probe",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage:       kpreceipt.CoverageFailed,
						CoverageReason: custom,
						Version:        "1.0.0",
					}, nil
				},
			},
		},
		Resolve: mapResolver{"probe": "/bin/true"},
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
	if out.Tools[0].CoverageReason != custom {
		t.Fatalf("reason %q want %q", out.Tools[0].CoverageReason, custom)
	}
}
