package kpcodesecurity

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// runSecretOnly scans a tree whose only file is conf.py holding a synthetic token. The token is
// assembled here so that no literal in this repository looks like a secret. semgrep completes
// with no finding, so only the gitleaks row can keep the run from clean.
func runSecretOnly(t *testing.T, resolver testMapResolver) *kpreceipt.RunReceipt {
	t.Helper()
	kpinventory.SetHostProbe(kpinventory.HermeticHostProbe())
	t.Cleanup(kpinventory.ResetHostProbe)
	root := t.TempDir()
	token := strings.Join([]string{"gh", "p_"}, "") + strings.Repeat("aB3dE6", 6)
	if err := os.WriteFile(filepath.Join(root, "conf.py"), []byte("t = '"+token+"'\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	scan := func(_ context.Context, _ string, args []string, dir string) ([]byte, []byte, int, error) {
		switch args[0] {
		case "--help":
			return []byte("  git   scan git repositories\n"), nil, 0, nil
		case "version":
			return []byte("8.30.1\n"), nil, 0, nil
		}
		body, err := os.ReadFile(filepath.Join(dir, "conf.py"))
		if err != nil || !strings.Contains(string(body), token) {
			return []byte("[]"), nil, 0, nil
		}
		row, err := json.Marshal([]map[string]any{{"RuleID": "github-pat", "File": "conf.py", "StartLine": 1, "EndLine": 1}})
		return row, nil, 1, err
	}
	deps := stubDeps(t, false)
	deps.Inventory = kpinventory.Inventory
	deps.Plan = func(doc kpinventory.Document) []kpinventory.ToolPlanEntry {
		out := []kpinventory.ToolPlanEntry{{Adapter: "semgrep", SignalIDs: []string{"lang.python"}}}
		for _, e := range kpinventory.PlanTools(doc, kpinventory.MissionCodeSecurity) {
			if e.Adapter == kpadapter.GitleaksToolName {
				out = append(out, e)
			}
		}
		return out
	}
	deps.Runner = &kpadapter.Runner{
		Adapters: map[string]kpadapter.Adapter{
			"semgrep":                  &stubAdapter{coverage: kpreceipt.CoverageCompleted},
			kpadapter.GitleaksToolName: &kpadapter.GitleaksAdapter{HeadSHA: testHeadSHA, Exec: scan},
		},
		Resolve: resolver,
	}
	res, err := Run(context.Background(), RunOptions{Root: root, OutDir: t.TempDir(), Policy: kppolicy.Default(), Deps: deps})
	if err != nil {
		t.Fatal(err)
	}
	return res.Receipt
}

func TestRun_secretInTreeWithoutSignalsIsFound(t *testing.T) {
	receipt := runSecretOnly(t, testMapResolver{"semgrep": "/bin/semgrep", kpadapter.GitleaksToolName: "/bin/gitleaks"})
	if v := receipt.Verdict(); v != kpreceipt.VerdictFindings {
		t.Fatalf("verdict %q, gitleaks %+v", v, toolRow(receipt, kpadapter.GitleaksToolName))
	}
	if len(receipt.Findings) != 1 || receipt.Findings[0].Location.Path != "conf.py" {
		t.Fatalf("findings %+v", receipt.Findings)
	}
}

func TestRun_noSecretScanIsNeverClean(t *testing.T) {
	receipt := runSecretOnly(t, testMapResolver{"semgrep": "/bin/semgrep"})
	if row := toolRow(receipt, kpadapter.GitleaksToolName); row.Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("gitleaks %+v", row)
	}
	if v := receipt.Verdict(); v != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q without a secret scan", v)
	}
}
