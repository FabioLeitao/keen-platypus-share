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

func testZizmorEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   ZizmorToolName,
		SignalIDs: []string{"ci.github_actions"},
	}
}

func TestZizmorArgs_MatchFPCPlusJSON(t *testing.T) {
	fpc := FPCZizmorArgs(".github/workflows")
	if len(fpc) != 1 || fpc[0] != ".github/workflows" {
		t.Fatalf("fpc args %v", fpc)
	}
	args := buildZizmorArgs(".github/workflows", "", false)
	want := []string{".github/workflows", "--format", "json-v1", "--no-exit-codes"}
	if len(args) != len(want) {
		t.Fatalf("args %v", args)
	}
	for i := range want {
		if args[i] != want[i] {
			t.Fatalf("args[%d]=%q want %q", i, args[i], want[i])
		}
	}
}

func TestZizmorAdapter_NotApplicable_NoWorkflowDir(t *testing.T) {
	root := t.TempDir()
	spawned := false
	adapter := &ZizmorAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testZizmorEntry(), "/bin/zizmor")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("must not exec without .github/workflows")
	}
	if res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestZizmorAdapter_NotApplicable_NoSignalIDs(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".github", "workflows"), 0o755); err != nil {
		t.Fatal(err)
	}
	spawned := false
	adapter := &ZizmorAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, kpinventory.ToolPlanEntry{Adapter: ZizmorToolName}, "/bin/zizmor")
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

func TestZizmorAdapter_StubJSON_Completed(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".github", "workflows"), 0o755); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(filepath.Join("testdata", "zizmor", "sample.json"))
	if err != nil {
		t.Fatal(err)
	}
	raw = []byte(strings.ReplaceAll(string(raw), "/tmp/repo", root))
	adapter := &ZizmorAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) >= 1 && args[0] == "--version" {
			return []byte("zizmor 1.30.0\n"), nil, 0, nil
		}
		return raw, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testZizmorEntry(), "/bin/zizmor")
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
	if f.RuleID != "unpinned-uses" || f.Tool != ZizmorToolName {
		t.Fatalf("finding %+v", f)
	}
	if f.Location.Path != ".github/workflows/ci.yml" || f.Location.StartLine != 10 {
		t.Fatalf("location %+v", f.Location)
	}
}

func TestZizmorAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".github", "workflows"), 0o755); err != nil {
		t.Fatal(err)
	}
	adapter := &ZizmorAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, []byte("fatal\n"), 1, nil
	}
	res, err := adapter.Run(context.Background(), root, testZizmorEntry(), "/bin/zizmor")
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

func TestRunner_ZizmorAbsent_NotInstalled(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, ".github", "workflows"), 0o755); err != nil {
		t.Fatal(err)
	}
	runner := Runner{
		Adapters: map[string]Adapter{ZizmorToolName: &ZizmorAdapter{HeadSHA: testHeadSHA}},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{testZizmorEntry()},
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
