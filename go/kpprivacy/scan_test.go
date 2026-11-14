package kpprivacy

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestValidateScopedPaths_rejectsTraversal(t *testing.T) {
	repo := t.TempDir()
	if err := validateScopedPaths(repo, []string{"../outside/secret.csv"}); err == nil {
		t.Fatal("expected error for traversal")
	}
	if err := validateScopedPaths(repo, []string{"/etc/passwd"}); err == nil {
		t.Fatal("expected error for absolute path outside repo")
	}
}

func TestRunDataBoarScan_argvContainsConfigNeverWeb(t *testing.T) {
	var seenArgs []string
	var seenDir string
	session, err := runDataBoarScan(context.Background(), "/bin/data-boar", t.TempDir(), "/repo", []string{"testdata/a.csv"}, ScanConfig{
		ScanExec: func(_ context.Context, _ string, args []string, dir string) ([]byte, []byte, int, error) {
			seenArgs = args
			seenDir = dir
			return []byte("Scan session: abc123\n"), nil, 0, nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if session != "abc123" {
		t.Fatalf("session %q", session)
	}
	if seenDir == "" || seenDir == "/repo" {
		t.Fatalf("work dir should be temp work area, got %q", seenDir)
	}
	joined := strings.Join(seenArgs, " ")
	if !strings.Contains(joined, "--config") {
		t.Fatalf("args %v missing --config", seenArgs)
	}
	for _, a := range seenArgs {
		if a == "--web" {
			t.Fatalf("must not pass --web: %v", seenArgs)
		}
	}
}

func TestRunDataBoarScan_nonZeroExit_failed(t *testing.T) {
	_, err := runDataBoarScan(context.Background(), "/bin/data-boar", t.TempDir(), "/repo", []string{"testdata/a.csv"}, ScanConfig{
		ScanExec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
			return nil, []byte("boom"), 2, nil
		},
	})
	if err == nil {
		t.Fatal("expected error")
	}
	if !strings.Contains(err.Error(), "exit") {
		t.Fatalf("err %v", err)
	}
}

func TestRunDataBoarScan_missingSessionLine_failed(t *testing.T) {
	_, err := runDataBoarScan(context.Background(), "/bin/data-boar", t.TempDir(), "/repo", []string{"testdata/a.csv"}, ScanConfig{
		ScanExec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
			return []byte("done\n"), nil, 0, nil
		},
	})
	if err == nil {
		t.Fatal("expected error for missing session line")
	}
}

func TestRunPrivacyAdapter_scanStubSuccess(t *testing.T) {
	repo := t.TempDir()
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("col\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	stub := writeScanCapableStub(t)
	inv, paths := testInventoryWithDataCSV(repo)
	l1Stub := []byte(`{"contract_version":"1.0.0","kind":"metadata_manifest","plane":"L1","findings":[{"finding_id":"filesystem#0","pattern":"TEST_PATTERN","source_type":"filesystem","location":"testdata/a.csv","sensitivity":"high"}]}`)
	res, err := RunPrivacyAdapter(context.Background(), repo, testDataBoarEntry(), Config{
		Resolve: Resolver{
			Getenv:   func(string) string { return stub },
			LookPath: func(string) (string, error) { return "", os.ErrNotExist },
		},
		Inventory:   inv,
		ScopedPaths: paths,
		HeadSHA:     testHeadSHA,
		Scan: ScanConfig{
			ScanExec: func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
				if len(args) >= 1 && args[0] == "--config" {
					return []byte("Scan session: stub-session-1\n"), nil, 0, nil
				}
				if len(args) >= 2 && args[0] == "--export-l1" {
					return l1Stub, nil, 0, nil
				}
				return nil, nil, 1, nil
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Tool.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Tool.Coverage)
	}
	if res.SessionID == "" {
		t.Fatal("expected session id")
	}
	if len(res.Findings) != 1 {
		t.Fatalf("findings %d want 1", len(res.Findings))
	}
	if res.Findings[0].RuleID != "boar/TEST_PATTERN" {
		t.Fatalf("rule_id %q", res.Findings[0].RuleID)
	}
}

func testInventoryWithDataCSV(_ string) (kpinventory.Document, []string) {
	return kpinventory.Document{}, []string{"testdata/a.csv"}
}

func writeScanCapableStub(t *testing.T) string {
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

func TestRunPrivacyAdapter_malformedSyntheticManifest(t *testing.T) {
	repo := t.TempDir()
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte("["), 0o644); err != nil {
		t.Fatal(err)
	}
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("col\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	stub := writeScanCapableStub(t)
	l1Stub := []byte(`{"contract_version":"1.0.0","kind":"metadata_manifest","plane":"L1","findings":[{"finding_id":"filesystem#0","pattern":"TEST_PATTERN","source_type":"filesystem","location":"testdata/a.csv"}]}`)
	res, err := RunPrivacyAdapter(context.Background(), repo, testDataBoarEntry(), Config{
		AllowWorkingTreeManifest: true,
		Resolve: Resolver{
			Getenv:   func(string) string { return stub },
			LookPath: func(string) (string, error) { return "", os.ErrNotExist },
		},
		ScopedPaths: []string{"testdata/a.csv"},
		HeadSHA:     testHeadSHA,
		Scan: ScanConfig{
			ScanExec: func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
				if len(args) >= 1 && args[0] == "--config" {
					return []byte("Scan session: stub-session-1\n"), nil, 0, nil
				}
				if len(args) >= 2 && args[0] == "--export-l1" {
					return l1Stub, nil, 0, nil
				}
				return nil, nil, 1, nil
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Tool.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q want failed", res.Tool.Coverage)
	}
	if !strings.Contains(res.Diagnostic, syntheticManifestName) {
		t.Fatalf("diagnostic %q should mention manifest", res.Diagnostic)
	}
}

func TestRunPrivacyAdapter_scanFailure_zeroFindings(t *testing.T) {
	repo := t.TempDir()
	stub := writeScanCapableStub(t)
	res, err := RunPrivacyAdapter(context.Background(), repo, testDataBoarEntry(), Config{
		Resolve: Resolver{
			Getenv:   func(string) string { return stub },
			LookPath: func(string) (string, error) { return "", os.ErrNotExist },
		},
		ScopedPaths: []string{"testdata/a.csv"},
		HeadSHA:     testHeadSHA,
		Scan: ScanConfig{
			ScanExec: func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
				return nil, nil, 2, nil
			},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Tool.Coverage != kpreceipt.CoverageFailed {
		t.Fatalf("coverage %q", res.Tool.Coverage)
	}
	if len(res.Findings) != 0 {
		t.Fatalf("findings %d", len(res.Findings))
	}
}
