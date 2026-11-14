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

func testGoLangEntry(adapter string) kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{Adapter: adapter, SignalIDs: []string{"lang.go"}}
}

func testIacEntry(adapter string) kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{Adapter: adapter, SignalIDs: []string{"iac.terraform"}}
}

func testDockerfileEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{Adapter: HadolintToolName, SignalIDs: []string{"iac.dockerfile"}}
}

func testClojureEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{Adapter: AntqToolName, SignalIDs: []string{"lang.clojure"}}
}

func readAdapterFixture(tool string) []byte {
	raw, err := os.ReadFile(filepath.Join("testdata", tool, "sample.json"))
	if err != nil {
		panic(err)
	}
	return raw
}

func kicsExecStub(report []byte) ToolExec {
	return func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "version" {
			return []byte("2.1.0\n"), nil, 0, nil
		}
		var outDir string
		for i := 0; i+1 < len(args); i++ {
			if args[i] == "-o" {
				outDir = args[i+1]
				break
			}
		}
		if outDir != "" {
			_ = os.WriteFile(filepath.Join(outDir, "results.json"), report, 0o644)
		}
		return nil, nil, 0, nil
	}
}

func versionStub(versionLine string) ToolExec {
	return func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 1 && (args[0] == "--version" || args[0] == "-version" || args[0] == "version") {
			return []byte(versionLine), nil, 0, nil
		}
		return nil, nil, 0, nil
	}
}

func mergeExec(primary ToolExec, version ToolExec) ToolExec {
	return func(ctx context.Context, bin string, args []string, dir string) ([]byte, []byte, int, error) {
		if len(args) >= 1 {
			switch args[0] {
			case "--version", "-version", "version":
				return version(ctx, bin, args, dir)
			}
		}
		return primary(ctx, bin, args, dir)
	}
}

// --- govulncheck ---

func TestGovulncheckAdapter_NoRootGoMod_FailsWithoutExec(t *testing.T) {
	root := t.TempDir()
	spawned := false
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testGoLangEntry(GovulncheckToolName), "/bin/govulncheck")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("must not exec when root has no go.mod")
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if res.CoverageReason != govulncheckNoGoModReason || strings.Contains(res.CoverageReason, "multi-module") {
		t.Fatalf("reason %q", res.CoverageReason)
	}
}

func TestGovulncheckAdapter_NestedGoMod_NamesMultiModuleLayout(t *testing.T) {
	root := t.TempDir()
	modDir := filepath.Join(root, "mod")
	if err := os.MkdirAll(modDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(modDir, "go.mod"), []byte("module example.com/mod\n\ngo 1.24.0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	spawned := false
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), root, testGoLangEntry(GovulncheckToolName), "/bin/govulncheck")
	if err != nil {
		t.Fatal(err)
	}
	if spawned {
		t.Fatal("must not exec when only a nested go.mod exists")
	}
	if res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Coverage)
	}
	if res.CoverageReason != govulncheckNoRootGoModReason {
		t.Fatalf("reason %q", res.CoverageReason)
	}
}

func TestRunner_GovulncheckNestedGoMod_ReceiptReason(t *testing.T) {
	root := t.TempDir()
	modDir := filepath.Join(root, "mod")
	if err := os.MkdirAll(modDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(modDir, "go.mod"), []byte("module example.com/mod\n\ngo 1.24.0\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		t.Fatal("must not exec when only a nested go.mod exists")
		return nil, nil, 0, nil
	}
	runner := Runner{
		Adapters: map[string]Adapter{GovulncheckToolName: adapter},
		Resolve:  mapResolver{GovulncheckToolName: "/bin/true"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      root,
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{testGoLangEntry(GovulncheckToolName)},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	if out.Tools[0].CoverageReason != govulncheckNoRootGoModReason {
		t.Fatalf("reason %q", out.Tools[0].CoverageReason)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
}

func TestGovulncheckAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("govulncheck")
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = mergeExec(func(_ context.Context, _ string, _ []string, _ string) ([]byte, []byte, int, error) {
		return raw, nil, 0, nil
	}, versionStub("v1.8.0\n"))
	res, err := adapter.Run(context.Background(), ".", testGoLangEntry(GovulncheckToolName), "/bin/govulncheck")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "GO-2024-TEST" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
}

func TestGovulncheckAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: GovulncheckToolName}, "/bin/govulncheck")
	if err != nil || spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q err %v", spawned, res.Coverage, err)
	}
}

func TestGovulncheckAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &GovulncheckAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, err := adapter.Run(context.Background(), ".", testGoLangEntry(GovulncheckToolName), "/bin/govulncheck")
	if err != nil || res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q findings %d err %v", res.Coverage, len(res.Findings), err)
	}
	if res.CoverageReason != "" {
		t.Fatalf("reason %q", res.CoverageReason)
	}
}

func TestRunner_GovulncheckAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, GovulncheckToolName, &GovulncheckAdapter{HeadSHA: testHeadSHA}, testGoLangEntry(GovulncheckToolName))
}

// --- gosec ---

func TestGosecAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("gosec")
	adapter := &GosecAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = mergeExec(func(_ context.Context, _ string, _ []string, _ string) ([]byte, []byte, int, error) {
		return raw, nil, 1, nil
	}, versionStub("2.22.0\n"))
	res, err := adapter.Run(context.Background(), ".", testGoLangEntry(GosecToolName), "/bin/gosec")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 || res.Findings[0].RuleID != "G101" {
		t.Fatalf("coverage %q findings %+v", res.Coverage, res.Findings)
	}
}

func TestGosecAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &GosecAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: GosecToolName}, "/bin/gosec")
	if spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q", spawned, res.Coverage)
	}
}

func TestGosecAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &GosecAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testGoLangEntry(GosecToolName), "/bin/gosec")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
}

func TestRunner_GosecAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, GosecToolName, &GosecAdapter{HeadSHA: testHeadSHA}, testGoLangEntry(GosecToolName))
}

// --- hadolint ---

func TestHadolintAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("hadolint")
	adapter := &HadolintAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	adapter.Exec = mergeExec(func(_ context.Context, _ string, _ []string, _ string) ([]byte, []byte, int, error) {
		return raw, nil, 1, nil
	}, versionStub("2.12.0\n"))
	res, err := adapter.Run(context.Background(), ".", testDockerfileEntry(), "/bin/hadolint")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
}

func TestHadolintAdapter_NotApplicable_NoExec(t *testing.T) {
	adapter := &HadolintAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	spawned := false
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: HadolintToolName}, "/bin/hadolint")
	if spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q", spawned, res.Coverage)
	}
}

func TestHadolintAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &HadolintAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testDockerfileEntry(), "/bin/hadolint")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_HadolintAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, HadolintToolName, &HadolintAdapter{HeadSHA: testHeadSHA}, testDockerfileEntry())
}

// --- kics ---

func TestKicsAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("kics")
	adapter := &KicsAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = kicsExecStub(raw)
	res, err := adapter.Run(context.Background(), ".", testIacEntry(KicsToolName), "/bin/kics")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
}

func TestKicsAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &KicsAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: KicsToolName}, "/bin/kics")
	if spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q", spawned, res.Coverage)
	}
}

func TestKicsAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &KicsAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testIacEntry(KicsToolName), "/bin/kics")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_KicsAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, KicsToolName, &KicsAdapter{HeadSHA: testHeadSHA}, testIacEntry(KicsToolName))
}

// --- trivy config ---

func TestTrivyAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("trivy")
	adapter := &TrivyAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = mergeExec(func(_ context.Context, _ string, _ []string, _ string) ([]byte, []byte, int, error) {
		return raw, nil, 1, nil
	}, versionStub("0.58.0\n"))
	res, err := adapter.Run(context.Background(), ".", testIacEntry(TrivyToolName), "/bin/trivy")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 || res.Findings[0].RuleID != "DS002" {
		t.Fatalf("coverage %q findings %+v", res.Coverage, res.Findings)
	}
}

func TestTrivyAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &TrivyAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: TrivyToolName}, "/bin/trivy")
	if spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q", spawned, res.Coverage)
	}
}

func TestTrivyAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &TrivyAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testIacEntry(TrivyToolName), "/bin/trivy")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_TrivyAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, TrivyToolName, &TrivyAdapter{HeadSHA: testHeadSHA}, testIacEntry(TrivyToolName))
}

// --- antq ---

func TestAntqAdapter_StubJSON_Completed(t *testing.T) {
	raw := readAdapterFixture("antq")
	adapter := &AntqAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = mergeExec(func(_ context.Context, _ string, _ []string, _ string) ([]byte, []byte, int, error) {
		return raw, nil, 1, nil
	}, versionStub("2.11.0\n"))
	res, err := adapter.Run(context.Background(), ".", testClojureEntry(), "/bin/antq")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
}

func TestAntqAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &AntqAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: AntqToolName}, "/bin/antq")
	if spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage %q", spawned, res.Coverage)
	}
}

func TestAntqAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &AntqAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testClojureEntry(), "/bin/antq")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestRunner_AntqAbsent_NotInstalled(t *testing.T) {
	runAdapterAbsentRunner(t, AntqToolName, &AntqAdapter{HeadSHA: testHeadSHA}, testClojureEntry())
}

func runAdapterAbsentRunner(t *testing.T, name string, adapter Adapter, entry kpinventory.ToolPlanEntry) {
	t.Helper()
	runner := Runner{
		Adapters: map[string]Adapter{name: adapter},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{entry},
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
