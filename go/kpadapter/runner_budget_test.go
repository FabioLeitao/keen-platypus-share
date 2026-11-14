package kpadapter

import (
	"context"
	"encoding/json"
	"testing"
	"time"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpbudget"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_budgetExhausted_skipsAndMarksIncomplete(t *testing.T) {
	plan := []kpinventory.ToolPlanEntry{
		{Adapter: "alpha", SignalIDs: []string{"lang.go"}},
		{Adapter: "beta", SignalIDs: []string{"lang.go"}},
	}
	runner := Runner{
		MaxParallel: 1,
		Adapters: map[string]Adapter{
			"alpha": &fakeAdapter{
				name: "alpha",
				run: func(ctx context.Context, _ string, _ kpinventory.ToolPlanEntry, _ string) (Result, error) {
					<-ctx.Done()
					return Result{Version: "1"}, ctx.Err()
				},
			},
			"beta": &fakeAdapter{
				name: "beta",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					t.Fatal("beta must not start after budget")
					return Result{}, nil
				},
			},
		},
		Resolve: mapResolver{"alpha": "/bin/alpha", "beta": "/bin/beta"},
		Timeout: time.Minute,
	}
	ctx, cancel := kpbudget.WithSecondsAt(context.Background(), 1, time.Now().Add(-time.Second))
	defer cancel()
	out, err := runner.Run(ctx, RunRequest{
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
	if out.Tools[0].Coverage != kpreceipt.CoverageNotRun || out.Tools[0].CoverageReason != kpbudget.ExhaustedReason {
		t.Fatalf("alpha %+v", out.Tools[0])
	}
	if out.Tools[1].Coverage != kpreceipt.CoverageNotRun || out.Tools[1].CoverageReason != kpbudget.ExhaustedReason {
		t.Fatalf("beta %+v", out.Tools[1])
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestRunner_maxParallel1_goldenReceiptBytes(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{
			"semgrep": &fakeAdapter{
				name: "semgrep",
				run: func(context.Context, string, kpinventory.ToolPlanEntry, string) (Result, error) {
					return Result{
						Coverage: kpreceipt.CoverageCompleted,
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
	baseline, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	out2, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      testPlanSemgrepOnly(),
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	again, err := json.Marshal(out2)
	if err != nil {
		t.Fatal(err)
	}
	if string(again) != string(baseline) {
		t.Fatalf("sequential runs differ:\n%s\n---\n%s", baseline, again)
	}
}
