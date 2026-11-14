package kpadapter

import (
	"context"
	"sync/atomic"
	"testing"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_maxParallel2_runsBothAdapters(t *testing.T) {
	var ran atomic.Int32
	plan := []kpinventory.ToolPlanEntry{
		{Adapter: "alpha", SignalIDs: []string{"lang.go"}},
		{Adapter: "beta", SignalIDs: []string{"lang.go"}},
	}
	runner := Runner{
		MaxParallel: 2,
		Adapters: map[string]Adapter{
			"alpha": &fakeAdapter{name: "alpha", run: slowStub(&ran, "alpha")},
			"beta":  &fakeAdapter{name: "beta", run: slowStub(&ran, "beta")},
		},
		Resolve: mapResolver{"alpha": "/bin/alpha", "beta": "/bin/beta"},
		Timeout: time.Minute,
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root: ".", Inventory: testInventory(), Plan: plan, Snapshot: testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if ran.Load() != 2 {
		t.Fatalf("ran %d", ran.Load())
	}
	if out.Tools[0].Name != "alpha" || out.Tools[1].Name != "beta" {
		t.Fatalf("sorted tools %+v", out.Tools)
	}
}

func TestRunner_maxParallel2_budgetCancelsSlowAdapter(t *testing.T) {
	plan := []kpinventory.ToolPlanEntry{
		{Adapter: "fast", SignalIDs: []string{"lang.go"}},
		{Adapter: "slow", SignalIDs: []string{"lang.go"}},
	}
	runner := Runner{
		MaxParallel: 2,
		Adapters: map[string]Adapter{
			"fast": &fakeAdapter{
				name: "fast",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{Coverage: kpreceipt.CoverageCompleted, Version: "1"}, nil
				},
			},
			"slow": &fakeAdapter{
				name: "slow",
				run: func(ctx context.Context, _ string, _ kpinventory.ToolPlanEntry, _ string) (Result, error) {
					<-ctx.Done()
					return Result{Version: "1"}, ctx.Err()
				},
			},
		},
		Resolve: mapResolver{"fast": "/bin/fast", "slow": "/bin/slow"},
		Timeout: time.Minute,
	}
	ctx, cancel := kpbudget.WithSecondsAt(context.Background(), 1, time.Now().Add(-time.Second))
	defer cancel()
	out, err := runner.Run(ctx, RunRequest{
		Root: ".", Inventory: testInventory(), Plan: plan, Snapshot: testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", out.Verdict())
	}
	for _, tool := range out.Tools {
		if tool.Name == "slow" {
			if tool.Coverage != kpreceipt.CoverageNotRun && tool.Coverage != kpreceipt.CoverageFailed {
				t.Fatalf("slow %+v", tool)
			}
			if tool.CoverageReason != kpbudget.ExhaustedReason {
				t.Fatalf("slow %+v", tool)
			}
		}
	}
}

func slowStub(ran *atomic.Int32, name string) func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
	return func(ctx context.Context, _ string, _ kpinventory.ToolPlanEntry, _ string) (Result, error) {
		ran.Add(1)
		time.Sleep(5 * time.Millisecond)
		return Result{Coverage: kpreceipt.CoverageCompleted, Version: "1", Findings: []kpreceipt.Finding{
			sampleFinding(name),
		}}, nil
	}
}
