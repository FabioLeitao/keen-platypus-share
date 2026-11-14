package kpcodesecurity

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_gitleaksFindingSurvivesWhenPathRemovedFromWorkingTree(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	initDeletedSecretRepo(t, root)

	inv := kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: strings.Repeat("1", 64),
	}
	plan := []kpinventory.ToolPlanEntry{{
		Adapter:   kpadapter.GitleaksToolName,
		SignalIDs: []string{"lang.python"},
	}}
	runner := &kpadapter.Runner{
		Adapters: map[string]kpadapter.Adapter{
			kpadapter.GitleaksToolName: &stubGitleaksDeletedSecret{},
		},
		Resolve: testMapResolver{kpadapter.GitleaksToolName: "/bin/gitleaks"},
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
					Scope:              "full",
					BaseSHA:            testHeadSHA,
					HeadSHA:            testHeadSHA,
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
	if len(res.Receipt.Findings) != 1 {
		t.Fatalf("findings %v tools=%+v", res.Receipt.Findings, res.Receipt.Tools)
	}
	if res.Receipt.Findings[0].Location.Path != "leaked.py" {
		t.Fatalf("path %q", res.Receipt.Findings[0].Location.Path)
	}
	if res.Receipt.Tools[0].Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("gitleaks coverage %q", res.Receipt.Tools[0].Coverage)
	}
	scope, err := kpinventory.ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	if scope.Contains("leaked.py") {
		t.Fatal("leaked.py must not be in working-tree scan scope after git rm")
	}
}

type stubGitleaksDeletedSecret struct{}

func (stubGitleaksDeletedSecret) Name() string { return kpadapter.GitleaksToolName }

func (stubGitleaksDeletedSecret) Run(context.Context, string, kpinventory.ToolPlanEntry, string) (kpadapter.Result, error) {
	return kpadapter.Result{
		Coverage: kpreceipt.CoverageCompleted,
		Version:  "8.0.0",
		Findings: []kpreceipt.Finding{{
			RuleID:         "github-pat",
			Tool:           kpadapter.GitleaksToolName,
			ToolSeverity:   "high",
			CandidateState: kpreceipt.CandidateSuspected,
			Location: kpreceipt.Location{
				Path:        "leaked.py",
				StartLine:   1,
				EndLine:     1,
				SnapshotSHA: testHeadSHA,
			},
		}},
	}, nil
}

func initDeletedSecretRepo(t *testing.T, root string) {
	if err := os.WriteFile(filepath.Join(root, "pyproject.toml"), []byte("[project]\nname = \"x\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "leaked.py"), []byte("TOKEN = \"ghp_abcdefghijklmnopqrstuvwxyz123456\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git := func(args ...string) {
		argv := append([]string{"-C", root}, args...)
		if err := exec.Command("git", argv...).Run(); err != nil {
			t.Fatalf("git %v: %v", args, err)
		}
	}
	git("init", "-q")
	git("config", "user.email", "kp@test.invalid")
	git("config", "user.name", "kp-test")
	git("add", "pyproject.toml", "leaked.py")
	git("commit", "-q", "-m", "leak")
	git("rm", "leaked.py")
	if err := os.WriteFile(filepath.Join(root, "main.py"), []byte("print('ok')\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "main.py")
	git("commit", "-q", "-m", "remove leak")
}
