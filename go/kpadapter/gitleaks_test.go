package kpadapter

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func testGitleaksEntry() kpinventory.ToolPlanEntry {
	return kpinventory.ToolPlanEntry{
		Adapter:   GitleaksToolName,
		SignalIDs: []string{"lang.go"},
	}
}

func TestGitleaksArgs_MatchCheckAllPlusJSON(t *testing.T) {
	args := buildGitleaksArgs()
	want := []string{"git", ".", "--no-banner", "--redact", "--exit-code", "1", "--report-format", "json", "--report-path", "-"}
	if len(args) != len(want) {
		t.Fatalf("args %v", args)
	}
	for i := range want {
		if args[i] != want[i] {
			t.Fatalf("args[%d]=%q want %q", i, args[i], want[i])
		}
	}
}

func TestGitleaksAdapter_StubJSON_NormalizesWithoutSecret(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "gitleaks", "sample_report.json"))
	if err != nil {
		t.Fatal(err)
	}
	const leak = "SUPERSECRETVALUE1234567890"
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, bin string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 1 && args[0] == "version" {
			return []byte("8.30.1\n"), nil, 0, nil
		}
		return raw, nil, 1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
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
	if f.Location.Path != "config/leak.env" || f.Location.StartLine != 10 {
		t.Fatalf("location %+v", f.Location)
	}
	if !strings.HasPrefix(f.RuleID, "generic-api-key@") {
		t.Fatalf("rule_id %q", f.RuleID)
	}
	blob, _ := json.Marshal(res.Findings)
	if strings.Contains(string(blob), leak) {
		t.Fatalf("finding must not contain secret material: %s", blob)
	}
}

func TestGitleaksAdapter_ExecutionFailure_ZeroFindings(t *testing.T) {
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return nil, []byte("fatal\n"), 2, nil
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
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

func TestGitleaksAdapter_HelpWithoutGit_ReceiptKeepsFirstStderrLine(t *testing.T) {
	const secret = "SUPERSECRETVALUE1234567890"
	const stderrLine = `Error: unknown command "git" for "gitleaks"`
	var scanArgs []string
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 0 {
			t.Fatal("empty argv")
		}
		switch args[0] {
		case "--help":
			return []byte("Available Commands:\n  detect      detect secrets in code\n  version     display gitleaks version\n"), nil, 0, nil
		case "version":
			return []byte("version is set by build process\n"), nil, 0, nil
		default:
			scanArgs = append([]string(nil), args...)
			stderr := stderrLine + "\nsecret=" + secret + "\n"
			return nil, []byte(stderr), 1, nil
		}
	}
	runner := Runner{
		Adapters: map[string]Adapter{GitleaksToolName: adapter},
		Resolve:  mapResolver{GitleaksToolName: "/usr/bin/gitleaks"},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{testGitleaksEntry()},
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(scanArgs) == 0 || scanArgs[0] != "detect" {
		t.Fatalf("scan argv %v", scanArgs)
	}
	if strings.Contains(strings.Join(scanArgs, " "), "--no-git") {
		t.Fatalf("scan argv %v", scanArgs)
	}
	if out.Tools[0].Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", out.Tools[0].Coverage)
	}
	reason := out.Tools[0].CoverageReason
	if !strings.Contains(reason, stderrLine) {
		t.Fatalf("reason %q", reason)
	}
	if strings.Contains(reason, "no diagnostic captured") {
		t.Fatalf("reason %q", reason)
	}
	if strings.Contains(reason, secret) {
		t.Fatalf("reason leaked secret: %q", reason)
	}
}

func TestGitleaksAdapter_HelpListsGit_KeepsGitArgv(t *testing.T) {
	var scanArgs []string
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) == 0 {
			t.Fatal("empty argv")
		}
		switch args[0] {
		case "--help":
			return []byte("Available Commands:\n  detect      detect secrets\n  git         scan git repositories\n"), nil, 0, nil
		case "version":
			return []byte("8.18.0\n"), nil, 0, nil
		default:
			scanArgs = append([]string(nil), args...)
			return []byte("[]"), nil, 0, nil
		}
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	want := buildGitleaksArgs()
	if strings.Join(scanArgs, "\x00") != strings.Join(want, "\x00") {
		t.Fatalf("scan argv %v want %v", scanArgs, want)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Coverage)
	}
}

func TestGitleaksAdapter_NotApplicable_NoExec(t *testing.T) {
	spawned := false
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		spawned = true
		return nil, nil, 0, nil
	}
	res, err := adapter.Run(context.Background(), ".", kpinventory.ToolPlanEntry{Adapter: GitleaksToolName}, "/bin/gitleaks")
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

func TestRunner_GitleaksAbsent_NotInstalled(t *testing.T) {
	runner := Runner{
		Adapters: map[string]Adapter{GitleaksToolName: &GitleaksAdapter{HeadSHA: testHeadSHA}},
		Resolve:  mapResolver{},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      ".",
		Inventory: testInventory(),
		Plan:      []kpinventory.ToolPlanEntry{testGitleaksEntry()},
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
