package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpprivacy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunner_PrivacyCompletedSemgrepNotInstalled_ReceiptValidates(t *testing.T) {
	repo := t.TempDir()
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("col\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	stub := writeDataBoarScanStub(t)
	inv := kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: testInventory().DigestTreeSignals,
		Signals: []kpinventory.Signal{{
			ID:       "data.fixture",
			Category: "data",
			Paths:    []string{"testdata/a.csv"},
		}},
	}
	l1Stub := []byte(`{"contract_version":"1.0.0","kind":"metadata_manifest","plane":"L1","findings":[{"finding_id":"filesystem#0","pattern":"LGPD_CPF","source_type":"filesystem","location":"testdata/a.csv","sensitivity":"high"}]}`)
	plan := []kpinventory.ToolPlanEntry{
		{Adapter: kpprivacy.ToolName, SignalIDs: []string{"data.fixture"}},
		{Adapter: SemgrepToolName, SignalIDs: []string{"lang.go"}},
	}
	runner := Runner{
		Adapters: BuiltinAdapters(BuiltinAdapterOptions{
			HeadSHA:   testHeadSHA,
			Inventory: inv,
			Privacy: kpprivacy.Config{
				Scan: kpprivacy.ScanConfig{
					ScanExec: dataBoarStubScanExec(l1Stub),
				},
			},
		}),
		Resolve: mapResolver{kpprivacy.ToolName: stub},
	}
	out, err := runner.Run(context.Background(), RunRequest{
		Root:      repo,
		Inventory: inv,
		Plan:      plan,
		Snapshot:  testSnapshot(),
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := kpreceipt.ValidateRunReceipt(out); err != nil {
		t.Fatal(err)
	}
	if len(out.Tools) != 2 {
		t.Fatalf("tools %d", len(out.Tools))
	}
	var boarRow, semgrepRow kpreceipt.ToolRecord
	for _, tr := range out.Tools {
		switch tr.Name {
		case kpprivacy.ToolName:
			boarRow = tr
		case SemgrepToolName:
			semgrepRow = tr
		}
	}
	if boarRow.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("data-boar coverage %q", boarRow.Coverage)
	}
	if semgrepRow.Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("semgrep coverage %q", semgrepRow.Coverage)
	}
	if len(out.Findings) != 1 {
		t.Fatalf("findings %d want 1 from privacy only", len(out.Findings))
	}
	if out.Findings[0].Tool != kpprivacy.ToolName {
		t.Fatalf("finding tool %q", out.Findings[0].Tool)
	}
	if out.Findings[0].RuleID != "boar/LGPD_CPF" {
		t.Fatalf("rule_id %q", out.Findings[0].RuleID)
	}
	for _, f := range out.Findings {
		if f.Tool == SemgrepToolName {
			t.Fatal("semgrep must not contribute findings")
		}
	}
	if out.Verdict() != kpreceipt.VerdictIncomplete {
		t.Fatalf("verdict %q want incomplete (semgrep not_installed)", out.Verdict())
	}
}

func TestDataBoarAdapter_copiesDiagnosticToCoverageReason(t *testing.T) {
	repo := t.TempDir()
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("col\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	stub := writeDataBoarScanStub(t)
	l1Stub := []byte(`{"contract_version":"1.0.0","kind":"metadata_manifest","plane":"L1","findings":[{"finding_id":"filesystem#0","pattern":"LGPD_CPF","source_type":"filesystem","location":"testdata/a.csv","sensitivity":"high"}]}`)
	adapter := DataBoarAdapter{
		HeadSHA: testHeadSHA,
		Inventory: kpinventory.Document{
			SchemaVersion: "1",
			Signals: []kpinventory.Signal{{
				ID:       "data.fixture",
				Category: "data",
				Paths:    []string{"testdata/a.csv"},
			}},
		},
		Privacy: kpprivacy.Config{
			AllowWorkingTreeManifest: true,
			Scan: kpprivacy.ScanConfig{
				ScanExec: dataBoarStubScanExec(l1Stub),
			},
		},
	}
	res, err := adapter.Run(context.Background(), repo, kpinventory.ToolPlanEntry{
		Adapter:   kpprivacy.ToolName,
		SignalIDs: []string{"data.fixture"},
	}, stub)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(res.CoverageReason, "--dev-trust-working-tree-manifest") {
		t.Fatalf("diagnostic was not copied to coverage reason: %q", res.CoverageReason)
	}
	if strings.Contains(res.CoverageReason, repo) {
		t.Fatalf("absolute path in coverage reason: %q", res.CoverageReason)
	}
	if len(res.CoverageReason) > kpreceipt.MaxLenCoverageReason {
		t.Fatalf("len %d", len(res.CoverageReason))
	}
}

func TestPrivacyCoverageReason_dropsAbsolutePathAndBoundsLength(t *testing.T) {
	abs := t.TempDir()
	got := privacyCoverageReason("kp-privacy: boom " + abs + " tail")
	if strings.Contains(got, abs) {
		t.Fatalf("absolute path kept: %q", got)
	}
	if !strings.Contains(got, "boom") || !strings.Contains(got, "tail") {
		t.Fatalf("reason %q", got)
	}
	long := privacyCoverageReason(strings.Repeat("a", kpreceipt.MaxLenCoverageReason+80))
	if len(long) > kpreceipt.MaxLenCoverageReason {
		t.Fatalf("len %d", len(long))
	}
}

func writeDataBoarScanStub(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "data-boar")
	script := "#!/bin/sh\n" +
		"for a in \"$@\"; do\n" +
		"  case \"$a\" in\n" +
		"    --help) printf '%s' '--export-l1 SESSION'; exit 0 ;;\n" +
		"    --version) echo 'Data Boar 9.9.9-stub'; exit 0 ;;\n" +
		"  esac\n" +
		"done\n" +
		"case \"$1\" in\n" +
		"  --config) echo 'Scan session: stub-session-1'; exit 0 ;;\n" +
		"esac\n" +
		"exit 1\n"
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func dataBoarStubScanExec(l1JSON []byte) kpprivacy.ScanExec {
	return func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
		if len(args) >= 1 && args[0] == "--config" {
			return []byte("Scan session: stub-session-1\n"), nil, 0, nil
		}
		if len(args) >= 2 && args[0] == "--export-l1" {
			return l1JSON, nil, 0, nil
		}
		if len(args) >= 1 && args[0] == "--help" {
			return []byte("--export-l1"), nil, 0, nil
		}
		if len(args) >= 1 && args[0] == "--version" {
			return []byte("Data Boar 9.9.9-stub\n"), nil, 0, nil
		}
		return nil, nil, 1, nil
	}
}
