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

func TestRun_stubAdapter_writesOnlyUnderOut(t *testing.T) {
	root := t.TempDir()
	out := filepath.Join(t.TempDir(), "artifacts")
	other := filepath.Join(t.TempDir(), "elsewhere")
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{receiptFileName, reportMDName, reportSARIFName} {
		p := filepath.Join(out, name)
		if _, err := os.Stat(p); err != nil {
			t.Fatalf("missing %s: %v", name, err)
		}
		if _, err := os.Stat(filepath.Join(other, name)); !os.IsNotExist(err) {
			t.Fatalf("unexpected write outside out: %v", err)
		}
	}
	if res.Receipt.Verdict() != kpreceipt.VerdictFindings {
		t.Fatalf("verdict %q", res.Receipt.Verdict())
	}
	if ExitCode(res.Receipt, res.Policy) != ExitOK {
		t.Fatal("advisory must exit 0 with findings")
	}
}

func TestRun_incompleteNeverExitsClean(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps:   stubDeps(t, true),
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Receipt.Verdict() == kpreceipt.VerdictClean {
		t.Fatal("incomplete fixture must not be clean")
	}
	if got := ExitCode(res.Receipt, res.Policy); got != ExitIncomplete {
		t.Fatalf("incomplete exit %d want %d (not gate failure %d)", got, ExitIncomplete, ExitFindings)
	}
}

func TestCLI_report_invalidReceiptExit3(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(path, []byte("{"), 0o644); err != nil {
		t.Fatal(err)
	}
	code := RunCLI([]string{"report", "--receipt", path}, nil, os.Stderr)
	if code != ExitReceiptInvalid {
		t.Fatalf("code %d want %d", code, ExitReceiptInvalid)
	}
}

func TestCLI_run_usageExit2(t *testing.T) {
	if RunCLI([]string{"run"}, nil, os.Stderr) != ExitUsage {
		t.Fatal("expected usage exit")
	}
}

func stubDeps(t *testing.T, fail bool) RunDeps {
	t.Helper()
	inv := kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: strings.Repeat("1", 64),
	}
	plan := []kpinventory.ToolPlanEntry{{
		Adapter:   "semgrep",
		SignalIDs: []string{"lang.go"},
	}}
	cov := kpreceipt.CoverageCompleted
	if fail {
		cov = kpreceipt.CoverageFailed
	}
	runner := &kpadapter.Runner{
		Adapters: map[string]kpadapter.Adapter{
			"semgrep": &stubAdapter{
				coverage: cov,
				findings: []kpreceipt.Finding{{
					RuleID:         "TEST.RULE",
					Tool:           "semgrep",
					ToolSeverity:   "high",
					CandidateState: kpreceipt.CandidateSuspected,
					Location: kpreceipt.Location{
						Path:        "main.go",
						StartLine:   1,
						EndLine:     1,
						SnapshotSHA: testHeadSHA,
					},
				}},
			},
		},
		Resolve: testMapResolver{"semgrep": "/bin/semgrep"},
	}
	return RunDeps{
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
	}
}

type stubAdapter struct {
	coverage kpreceipt.CoverageState
	findings []kpreceipt.Finding
}

func (s *stubAdapter) Name() string { return "semgrep" }

type testMapResolver map[string]string

func (m testMapResolver) Resolve(name string) (string, string, error) {
	p, ok := m[name]
	if !ok || p == "" {
		return "", "", os.ErrNotExist
	}
	return p, "", nil
}

func (s *stubAdapter) Run(context.Context, string, kpinventory.ToolPlanEntry, string) (kpadapter.Result, error) {
	findings := s.findings
	if s.coverage != kpreceipt.CoverageCompleted {
		findings = nil
	}
	return kpadapter.Result{Coverage: s.coverage, Version: "stub-1.0", Findings: findings}, nil
}
