package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_noRulesSemgrep_writesReceiptExitIncomplete(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	out := t.TempDir()
	inv := kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: strings.Repeat("a", 64),
	}
	plan := []kpinventory.ToolPlanEntry{{
		Adapter:   kpadapter.SemgrepToolName,
		SignalIDs: []string{"lang.go"},
	}}
	runner := &kpadapter.Runner{
		Adapters: kpadapter.BuiltinAdapters(kpadapter.BuiltinAdapterOptions{HeadSHA: testHeadSHA}),
		Resolve:  testMapResolver{kpadapter.SemgrepToolName: "/bin/true"},
	}
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps: RunDeps{
			Inventory: func(string) (kpinventory.Document, error) { return inv, nil },
			Plan:      func(kpinventory.Document) []kpinventory.ToolPlanEntry { return plan },
			Snapshot: func(_, _, policyDigest string) (kpadapter.Snapshot, error) {
				digest := policyDigest
				if digest == "" {
					digest = testInstrDigest
				}
				return kpadapter.Snapshot{
					Repo:               "DataBoar/example",
					Mission:            kpinventory.MissionCodeSecurity,
					BaseSHA:            testHeadSHA,
					HeadSHA:            testHeadSHA,
					Scope:              "full",
					InstructionsDigest: digest,
					Timings: kpreceipt.Timings{
						StartedAt:  "2026-09-26T12:00:00Z",
						FinishedAt: "2026-09-26T12:00:05Z",
					},
				}, nil
			},
			Runner: runner,
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	receiptPath := filepath.Join(out, receiptFileName)
	data, err := os.ReadFile(receiptPath)
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := kpreceipt.ParseRunReceipt(strings.NewReader(string(data)))
	if err != nil {
		t.Fatal(err)
	}
	if err := kpreceipt.ValidateRunReceipt(parsed); err != nil {
		t.Fatal(err)
	}
	var semgrepTool *kpreceipt.ToolRecord
	for i := range parsed.Tools {
		if parsed.Tools[i].Name == kpadapter.SemgrepToolName {
			semgrepTool = &parsed.Tools[i]
			break
		}
	}
	if semgrepTool == nil {
		t.Fatal("semgrep tool missing from receipt")
	}
	if semgrepTool.Coverage != kpreceipt.CoverageNotConfigured {
		t.Fatalf("coverage %q", semgrepTool.Coverage)
	}
	if !strings.Contains(semgrepTool.CoverageReason, "--offline-bundle") || !strings.Contains(semgrepTool.CoverageReason, "MANIFEST.sha256") {
		t.Fatalf("coverage_reason %q", semgrepTool.CoverageReason)
	}
	if strings.Contains(semgrepTool.CoverageReason, "rules/") {
		t.Fatalf("coverage_reason offers target rules/: %q", semgrepTool.CoverageReason)
	}
	if parsed.SchemaVersion != "1.6" {
		t.Fatalf("schema %q", parsed.SchemaVersion)
	}
	if ExitCode(res.Receipt, res.Policy) != ExitNotConfigured {
		t.Fatalf("exit %d want %d", ExitCode(res.Receipt, res.Policy), ExitNotConfigured)
	}
	report := string(mustRead(t, filepath.Join(out, reportMDName)))
	if !strings.Contains(report, "--offline-bundle") || !strings.Contains(report, "MANIFEST.sha256") {
		t.Fatalf("report missing bundle guidance:\n%s", report)
	}
}
