package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// runSCA drives the real osv-scanner and grype adapters with scripted scanner output.
func runSCA(t *testing.T, files []string, grypeJSON string) *kpreceipt.RunReceipt {
	t.Helper()
	kpinventory.SetHostProbe(kpinventory.HermeticHostProbe())
	t.Cleanup(kpinventory.ResetHostProbe)
	root := t.TempDir()
	for _, rel := range files {
		if err := os.WriteFile(filepath.Join(root, rel), []byte("{}\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	script := func(stdout, stderr string, code int) kpadapter.ToolExec {
		return func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
			if len(args) == 1 && args[0] == "--version" {
				return []byte("1.2.3\n"), nil, 0, nil
			}
			return []byte(stdout), []byte(stderr), code, nil
		}
	}
	deps := stubDeps(t, false)
	deps.Inventory = kpinventory.Inventory
	deps.Plan = func(doc kpinventory.Document) []kpinventory.ToolPlanEntry {
		var out []kpinventory.ToolPlanEntry
		for _, e := range kpinventory.PlanTools(doc, kpinventory.MissionCodeSecurity) {
			if e.Adapter == kpadapter.OSVScannerToolName || e.Adapter == kpadapter.GrypeToolName {
				out = append(out, e)
			}
		}
		return out
	}
	deps.Runner = &kpadapter.Runner{
		Adapters: map[string]kpadapter.Adapter{
			// osv-scanner 2.6.0 on a tree with only deps.edn/project.clj: this text, exit 128.
			kpadapter.OSVScannerToolName: &kpadapter.OSVScannerAdapter{Exec: script("", "No package sources found, --help for usage information.\n", 128)},
			kpadapter.GrypeToolName:      &kpadapter.GrypeAdapter{HeadSHA: testHeadSHA, Exec: script(grypeJSON, "", 0)},
		},
		Resolve: testMapResolver{kpadapter.OSVScannerToolName: "/bin/osv-scanner", kpadapter.GrypeToolName: "/bin/grype"},
	}
	res, err := Run(context.Background(), RunOptions{Root: root, OutDir: t.TempDir(), Policy: kppolicy.Default(), Deps: deps})
	if err != nil {
		t.Fatal(err)
	}
	return res.Receipt
}

func TestRun_clojureOnlySCAIsNotCompleted(t *testing.T) {
	receipt := runSCA(t, []string{"deps.edn", "project.clj", "bb.edn", "shadow-cljs.edn"}, `{"matches":[]}`)
	if row := toolRow(receipt, kpadapter.OSVScannerToolName); row.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("osv-scanner %+v", row)
	}
	row := toolRow(receipt, kpadapter.GrypeToolName)
	if row.Coverage != kpreceipt.CoverageNotRun || row.CoverageReason != clojureSCAReason {
		t.Fatalf("grype claims a scan that read no package: %+v", row)
	}
	if v := receipt.Verdict(); v != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q", v)
	}
}

func TestRun_clojureSCAKeepsRealResults(t *testing.T) {
	// Another manifest is present: the scan may have read it.
	receipt := runSCA(t, []string{"deps.edn", "pom.xml"}, `{"matches":[]}`)
	if row := toolRow(receipt, kpadapter.GrypeToolName); row.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("grype %+v", row)
	}
	// A finding proves that something was read, for example a bundled jar.
	receipt = runSCA(t, []string{"deps.edn", "app.jar"}, `{"matches":[{"vulnerability":{"id":"CVE-2021-44228","severity":"Critical"},"artifact":{"locations":[{"path":"app.jar"}]}}]}`)
	if row := toolRow(receipt, kpadapter.GrypeToolName); row.Coverage != kpreceipt.CoverageCompleted || len(receipt.Findings) != 1 {
		t.Fatalf("grype %+v findings %v", row, receipt.Findings)
	}
}
