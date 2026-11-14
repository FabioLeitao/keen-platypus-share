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

func testOSVEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   OSVScannerToolName,
		SignalIDs: []string{"lockfile.go.sum"},
	}
}

func TestOSVScannerArgs_MatchCheckAllPlusJSON(t *testing.T) {
	args := buildOSVScannerArgs(false, "")
	if args[0] != "scan" || args[1] != "source" || args[2] != "-r" || args[3] != "." {
		t.Fatalf("args prefix %v", args)
	}
	if args[len(args)-2] != "--format" || args[len(args)-1] != "json" {
		t.Fatalf("format args %v", args)
	}
}

func TestOSVScannerArgs_offlineMode(t *testing.T) {
	args := buildOSVScannerArgs(true, "")
	if !containsArg(args, "--offline") || !containsArg(args, "--offline-vulnerabilities") {
		t.Fatalf("offline args %v", args)
	}
}

func TestOSVScannerAdapter_offlineExecAndSnapshotAge(t *testing.T) {
	const captured = "2026-09-21T00:00:00Z"
	adapter := &OSVScannerAdapter{
		HeadSHA: testHeadSHA,
		OfflineVulnDB: &OSVOfflineVulnDB{
			Name:       "osv-offline",
			CacheHome:  "/tmp/kp-osv-cache",
			CapturedAt: captured,
		},
		Exec: func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
			if len(args) == 1 && args[0] == "--version" {
				return []byte("2.6.0\n"), nil, 0, nil
			}
			if !containsArg(args, "--offline") {
				t.Fatalf("args %v", args)
			}
			return []byte(`{"results":[]}`), nil, 0, nil
		},
	}
	res, err := adapter.Run(context.Background(), repoRoot(t), testOSVEntry(), "/bin/osv-scanner")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Coverage)
	}
	age, err := kpreceipt.SnapshotAgeFromCaptured("osv-offline", kpreceipt.SnapshotKindVulnDB, captured, "2026-09-28T12:00:05Z")
	if err != nil {
		t.Fatal(err)
	}
	if age.AgeSeconds <= 0 {
		t.Fatalf("age %d", age.AgeSeconds)
	}
}

func containsArg(args []string, want string) bool {
	for _, a := range args {
		if a == want {
			return true
		}
	}
	return false
}

func TestOSVScannerAdapter_StubJSON_NormalizesFindings(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "osv", "sample_results.json"))
	if err != nil {
		t.Fatal(err)
	}
	root := repoRoot(t)
	adapter := &OSVScannerAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, bin string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "--version" {
			return []byte("2.6.0\n"), nil, 0, nil
		}
		return raw, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), root, testOSVEntry(), "/bin/osv-scanner")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if len(res.Findings) != 1 {
		t.Fatalf("findings %d", len(res.Findings))
	}
	f := res.Findings[0]
	if f.RuleID != "CVE-2026-99999@example.com/mod" {
		t.Fatalf("rule_id %q", f.RuleID)
	}
	if f.Location.Path != "go.sum" {
		t.Fatalf("path %q", f.Location.Path)
	}
	if f.ToolSeverity != "high" {
		t.Fatalf("severity %q", f.ToolSeverity)
	}
	if err := kpreceipt.ValidateRunReceipt(&kpreceipt.RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "DataBoar/example",
		Mission:            kpinventory.MissionCodeSecurity,
		BaseSHA:            testBaseSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "diff",
		InstructionsDigest: testInstr,
		Tools: []kpreceipt.ToolRecord{{
			Name: OSVScannerToolName, Version: res.Version, Coverage: kpreceipt.CoverageCompleted,
		}},
		Egress:   kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings:  testSnapshot().Timings,
		Findings: res.Findings,
	}); err != nil {
		t.Fatal(err)
	}
}

func TestOSVScannerAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &OSVScannerAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, err := adapter.Run(context.Background(), ".", testOSVEntry(), "/bin/osv-scanner")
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

func TestOSVScannerAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &OSVScannerAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: OSVScannerToolName}, "/bin/osv-scanner")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("must not exec")
	}
	if res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_OSVScannerAbsent_NotInstalled(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{OSVScannerToolName: &OSVScannerAdapter{HeadSHA: testHeadSHA}},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{testOSVEntry()},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(out.Findings) != 0 {
		t.Fatalf("findings %d", len(out.Findings))
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
}

func TestRepoRelativePath(t *testing.T) {
	root := "/repo"
	got, err := repoRelativePath(root, "/repo/go.sum")
	if err != nil {
		t.Fatal(err)
	}
	if got != "go.sum" {
		t.Fatalf("got %q", got)
	}
	_, err = repoRelativePath(root, "/outside/go.sum")
	if err == nil || !strings.Contains(err.Error(), "outside") {
		t.Fatalf("err %v", err)
	}
}
