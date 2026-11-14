package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func repoRoot(t *testing.T) string {
	t.Helper()
	root, err := filepath.Abs(filepath.Join("..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	return root
}

func testSemgrepEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   SemgrepToolName,
		SignalIDs: []string{"lang.go"},
	}
}

func TestSemgrepArgv_NeverAutoOrRegistryPack(t *testing.T) {
	cfg := filepath.Join(repoRoot(t), "rules", "semgrep")
	args := buildSemgrepArgs(cfg, kpinventory.ScanScope{}, false, nil)
	if err := validateSemgrepArgv(args); err != nil {
		t.Fatal(err)
	}
	for _, a := range args {
		if a == "auto" || strings.HasPrefix(a, "p/") {
			t.Fatalf("forbidden argv element %q in %v", a, args)
		}
		if a == "--x-ignore-semgrepignore-files" {
			t.Fatalf("untrusted argv must not ignore the tree file: %v", args)
		}
	}
}

func TestSemgrepAdapter_ManifestTampered_FailedZeroFindings(t *testing.T) {
	root := t.TempDir()
	rulesRoot := filepath.Join(root, "rules")
	semgrepDir := filepath.Join(rulesRoot, "semgrep")
	if err := os.MkdirAll(semgrepDir, 0o755); err != nil {
		t.Fatal(err)
	}
	rulePath := filepath.Join(semgrepDir, "kp-presence-advisory.yaml")
	if err := os.WriteFile(rulePath, []byte("rules: []\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	manifest := filepath.Join(rulesRoot, "MANIFEST.sha256")
	if err := os.WriteFile(manifest, []byte("0000000000000000000000000000000000000000000000000000000000000000  semgrep/kp-presence-advisory.yaml\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		t.Fatal("must not exec when manifest invalid")
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), "/bin/semgrep")
	if err == nil {
		t.Fatal("expected manifest error")
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}

func TestSemgrepAdapter_StubJSON_NormalizesFindings(t *testing.T) {
	root := repoRoot(t)
	jsonBytes, err := os.ReadFile(filepath.Join("testdata", "semgrep", "sample_results.json"))
	if err != nil {
		t.Fatal(err)
	}
	var logged []string
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, bin string, args []string, dir string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "--version" {
			return []byte("1.0.0-test\n"), nil, 0, nil
		}
		logged = append(logged, strings.Join(append([]string{bin}, args...), " "))
		if err := validateSemgrepArgv(args); err != nil {
			return nil, nil, 2, err
		}
		return jsonBytes, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), filepath.Join(root, "bin", "semgrep"))
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 2 {
		t.Fatalf("findings %d", len(res.Findings))
	}
	if res.Findings[0].RuleID != "kp.advisory.yaml-null-key" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
	if res.Findings[0].Tool != SemgrepToolName {
		t.Fatalf("tool %q", res.Findings[0].Tool)
	}
	if res.Findings[0].ToolSeverity != "medium" {
		t.Fatalf("severity %q want medium", res.Findings[0].ToolSeverity)
	}
	if res.Findings[1].ToolSeverity != "high" {
		t.Fatalf("severity %q want high", res.Findings[1].ToolSeverity)
	}
	if res.Findings[0].Location.SnapshotSHA != testHeadSHA {
		t.Fatalf("snapshot_sha %q", res.Findings[0].Location.SnapshotSHA)
	}
	if res.Findings[0].CandidateState != kpreceipt.CandidateSuspected {
		t.Fatalf("candidate %q", res.Findings[0].CandidateState)
	}
	if len(logged) != 1 {
		t.Fatalf("scan exec calls %d, log %v", len(logged), logged)
	}
	if strings.Contains(logged[0], " auto ") || strings.Contains(logged[0], " p/") {
		t.Fatalf("unsafe argv logged: %q", logged[0])
	}
}

func TestSemgrepAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	root := repoRoot(t)
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return []byte("[ERROR]: config failure\n"), nil, 2, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), "/bin/semgrep")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}

func TestSemgrepAdapter_rejectedFlagIsFailedNotClean(t *testing.T) {
	root := repoRoot(t)
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA, IgnoreTree: true}
	var got []string
	adapter.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		got = args
		return []byte(`{"results":[]}`), []byte("semgrep scan: unknown option '--x-ignore-semgrepignore-files'\n"), 2, nil
	}
	res, err := adapter.Run(context.Background(), root, testSemgrepEntry(), "/bin/semgrep")
	if err != nil {
		t.Fatal(err)
	}
	if !containsStr(got, "--x-ignore-semgrepignore-files") {
		t.Fatalf("adapter did not pass the internal flag: %v", got)
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}

func TestSemgrepAdapter_baseNegationDoesNotScan(t *testing.T) {
	spawned := false
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA, BaseIgnoreNegation: true}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return []byte(`{"results":[]}`), nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), t.TempDir(), testSemgrepEntry(), "/bin/semgrep")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("negation must not run semgrep")
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if res.CoverageReason == "" || len(res.Findings) != 0 {
		t.Fatalf("reason %q findings %d", res.CoverageReason, len(res.Findings))
	}
}

func TestSemgrepAdapter_NotApplicable_NoExec(t *testing.T) {
	root := repoRoot(t)
	spawned := false
	adapter := &SemgrepAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	entry := kpinventory.ToolPlanEntry{Adapter: SemgrepToolName, SignalIDs: nil}
	res, err := adapter.Run(context.Background(), root, entry, "/bin/semgrep")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("must not exec when not applicable")
	}
	if res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_SemgrepAdapter_Success_ValidatesReceipt(t *testing.T) {
	root := repoRoot(t)
	jsonBytes, err := os.ReadFile(filepath.Join("testdata", "semgrep", "sample_results.json"))
	if err != nil {
		t.Fatal(err)
	}
	semgrep := &SemgrepAdapter{HeadSHA: testHeadSHA}
	semgrep.Exec = func(_ context.Context, bin string, args []string, dir string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "--version" {
			return []byte("1.0.0-test\n"), nil, 0, nil
		}
		return jsonBytes, nil, 1, nil
	}
	runner := Runner{
		Adapters: map[string]Adapter{SemgrepToolName: semgrep},
		Resolve:  mapResolver{SemgrepToolName: "/opt/bin/semgrep"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      testPlanSemgrepOnly(),
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(out.Findings) != 2 {
		t.Fatalf("findings %d", len(out.Findings))
	}
	if out.Tools[0].SignalIDs[0] != "lang.go" {
		t.Fatalf("signal_ids %v", out.Tools[0].SignalIDs)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}
