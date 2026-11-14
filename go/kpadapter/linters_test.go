package kpadapter

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func testPythonEntry(adapter string) kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   adapter,
		SignalIDs: []string{"lang.python"},
	}
}

func testShellcheckEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   ShellcheckToolName,
		SignalIDs: []string{"lang.shell"},
	}
}

func TestFPCArgvParity_RuffBanditShellcheck(t *testing.T) {
	target := "."
	if !reflect.DeepEqual(FPCRuffCheckArgs(target), []string{"check", "."}) {
		t.Fatalf("ruff fpc args %v", FPCRuffCheckArgs(target))
	}
	if !reflect.DeepEqual(FPCBanditArgs(target), []string{"-r", "-q", "."}) {
		t.Fatalf("bandit fpc args %v", FPCBanditArgs(target))
	}
	wantFind := []string{
		".", "(", "-name", "*.sh", "-o", "-name", "*.bash", ")",
		"-type", "f", "-exec", "/bin/shellcheck", "{}", "+",
	}
	if got := FPCShellcheckFindArgs(".", "/bin/shellcheck"); !reflect.DeepEqual(got, wantFind) {
		t.Fatalf("shellcheck fpc find args\ngot  %v\nwant %v", got, wantFind)
	}
	emptyScope := kpinventory.ScanScope{}
	fpcPrefix := buildRuffArgs(".", emptyScope, false, "")[:2]
	if !reflect.DeepEqual(fpcPrefix, FPCRuffCheckArgs(".")) {
		t.Fatalf("ruff adapter must prefix fpc argv")
	}
	fpcBandit := buildBanditArgs(".", emptyScope, "")[:3]
	if !reflect.DeepEqual(fpcBandit, FPCBanditArgs(".")) {
		t.Fatalf("bandit adapter must prefix fpc argv")
	}
}

func TestBanditArgs_honorsIgnoredDirs(t *testing.T) {
	scope := kpinventory.ScanScope{IgnoredDirPrefixes: []string{".venv", "private"}}
	args := buildBanditArgs(".", scope, "")
	// bandit only skips a walked tree when -x carries the "./" prefix of its own walk
	// for the target "." (a bare ".venv" leaves a 654 MB virtualenv walked, #295).
	if !strings.Contains(strings.Join(args, " "), "-x ./.venv,./private") {
		t.Fatalf("bandit args %v", args)
	}
}

func TestRuffAdapter_StubJSON_Completed(t *testing.T) {
	raw, _ := os.ReadFile(filepath.Join("testdata", "ruff", "sample.json"))
	adapter := &RuffAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, bin string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) >= 1 && args[0] == "--version" {
			return []byte("0.9.0\n"), nil, 0, nil
		}
		return raw, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testPythonEntry(RuffToolName), "/bin/ruff")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "F401" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
}

func TestRuffAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &RuffAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, err := adapter.Run(context.Background(), ".", testPythonEntry(RuffToolName), "/bin/ruff")
	// Exit 2 is a tool crash. CoverageFailed is the result; a completed scan
	// with an empty finding list would hide that crash.
	if err != nil || res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
}

func TestRuffAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &RuffAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: RuffToolName}, "/bin/ruff")
	if err != nil || spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage=%q err=%v", spawned, res.Coverage, err)
	}
}

func TestBanditAdapter_StubJSON_Completed(t *testing.T) {
	raw, _ := os.ReadFile(filepath.Join("testdata", "bandit", "sample.json"))
	adapter := &BanditAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, bin string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) >= 1 && args[0] == "--version" {
			return []byte("1.7.0\n"), nil, 0, nil
		}
		return raw, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testPythonEntry(BanditToolName), "/bin/bandit")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "B105" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
}

func TestBanditAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &BanditAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, nil, 2, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testPythonEntry(BanditToolName), "/bin/bandit")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("res=%+v", res)
	}
}

func TestShellcheckAdapter_StubJSON_Completed(t *testing.T) {
	raw, _ := os.ReadFile(filepath.Join("testdata", "shellcheck", "sample.json"))
	adapter := &ShellcheckAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	adapter.Exec = func(_ context.Context, bin string, args []string, _ string) ([]byte, []byte, int, error) {
		if bin == "/bin/shellcheck" && len(args) == 1 && args[0] == "--version" {
			return []byte("0.10.0\n"), nil, 0, nil
		}
		if bin != "/bin/find" {
			t.Fatalf("expected find bin, got %q", bin)
		}
		if !strings.Contains(strings.Join(args, " "), "--format=json") {
			t.Fatalf("expected json format in find -exec args: %v", args)
		}
		return raw, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testShellcheckEntry(), "/bin/shellcheck")
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q findings %d", res.Coverage, len(res.Findings))
	}
	if res.Findings[0].RuleID != "SC2086" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
}

func TestShellcheckDecoder_repoRelativeAbsolutePath(t *testing.T) {
	root := t.TempDir()
	abs := filepath.Join(root, "scripts", "build.sh")
	stdout := []byte(fmt.Sprintf(
		`[{"file":"%s","line":1,"endLine":1,"level":"warning","code":2086}]`,
		abs,
	))
	findings, err := decodeShellcheckFindings(root, stdout, testHeadSHA)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 || findings[0].Location.Path != "scripts/build.sh" {
		t.Fatalf("findings %v", findings)
	}
}

func TestShellcheckAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &ShellcheckAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: ShellcheckToolName}, "/bin/shellcheck")
	if err != nil || spawned || res.Coverage != kpreceipt.CoverageNotApplicable {
		t.Fatalf("spawned=%v coverage=%q", spawned, res.Coverage)
	}
}

func TestShellcheckAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &ShellcheckAdapter{HeadSHA: testHeadSHA, FindPath: "/bin/find"}
	adapter.Exec = func(_ context.Context, bin string, _ []string, _ string) ([]byte, []byte, int, error) {
		if bin == "/bin/find" {
			return nil, nil, 2, nil
		}
		return nil, nil, 0, nil
	}
	res, _ := adapter.Run(context.Background(), ".", testShellcheckEntry(), "/bin/shellcheck")
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("res=%+v", res)
	}
}

func TestRunner_ShellcheckAbsent_NotInstalled(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{ShellcheckToolName: &ShellcheckAdapter{HeadSHA: testHeadSHA}},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root: ".", Inventory: testInventory(),
		Plan: []kpinventory.ToolPlanEntry{testShellcheckEntry()}, Snapshot: testSnapshot(),
	})
	if err != nil || len(out.Findings) != 0 || out.Tools[0].Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("out=%+v err=%v", out, err)
	}
}

func TestRunner_RuffAbsent_NotInstalled(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{RuffToolName: &RuffAdapter{HeadSHA: testHeadSHA}},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root: ".", Inventory: testInventory(),
		Plan: []kpinventory.ToolPlanEntry{testPythonEntry(RuffToolName)}, Snapshot: testSnapshot(),
	})
	if err != nil || out.Tools[0].Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
}
