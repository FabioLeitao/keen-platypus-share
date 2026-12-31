package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// oldGitleaks is a real executable that behaves like the Debian 8.16 package: any scan writes
// its report to a file named by --report-path, so "-" lands in the working directory.
func oldGitleaks(t *testing.T, help string) string {
	t.Helper()
	bin := filepath.Join(t.TempDir(), "gitleaks")
	script := "#!/bin/sh\ncase \"$1\" in\n--help) cat <<'EOT'\n" + help + "EOT\n;;\n" +
		"version) echo 'version is set by build process' ;;\n*) echo '[]' > ./- ;;\nesac\n"
	if err := os.WriteFile(bin, []byte(script), 0o700); err != nil { //#nosec G306 -- test stub must be executable
		t.Fatal(err)
	}
	return bin
}

func TestGitleaksAdapter_oldVersionIsRefusedAndTargetStaysClean(t *testing.T) {
	cases := map[string]string{
		"no git subcommand":   "  detect   detect secrets in code\n  -r, --report-path string   report file\n",
		"git but file report": "  git   scan git repositories\n  -r, --report-path string   report file\n",
	}
	for name, help := range cases {
		t.Run(name, func(t *testing.T) {
			root := t.TempDir()
			runner := Runner{
				Adapters: map[string]Adapter{GitleaksToolName: &GitleaksAdapter{HeadSHA: testHeadSHA}},
				Resolve:  mapResolver{GitleaksToolName: oldGitleaks(t, help)},
			}
			req := RunRequest{Root: root, Inventory: testInventory(), Snapshot: testSnapshot()}
			req.Plan = append(req.Plan, testGitleaksEntry())
			out, err := runner.Run(context.Background(), req)
			if err != nil {
				t.Fatal(err)
			}
			left, err := os.ReadDir(root)
			if err != nil {
				t.Fatal(err)
			}
			if len(left) != 0 {
				t.Fatalf("scan wrote into the target: %v", left)
			}
			row := out.Tools[0]
			if row.Coverage != kpreceipt.CoverageNotRun || !strings.Contains(row.CoverageReason, "gitleaks is too old") {
				t.Fatalf("row %+v", row)
			}
			if v := out.Verdict(); v != kpreceipt.VerdictIncomplete {
				t.Fatalf("verdict %q", v)
			}
		})
	}
}

func TestGitleaksAdapter_unreadableHelpNeverUsesDetect(t *testing.T) {
	var scan []string
	adapter := &GitleaksAdapter{HeadSHA: testHeadSHA}
	adapter.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if args[0] != "--help" {
			scan = args
		}
		return nil, []byte("Error: unknown command\n"), 1, nil
	}
	res, err := adapter.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
	if err != nil {
		t.Fatal(err)
	}
	if len(scan) == 0 || scan[0] == "detect" || res.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("argv %v coverage %q", scan, res.Coverage)
	}
}
