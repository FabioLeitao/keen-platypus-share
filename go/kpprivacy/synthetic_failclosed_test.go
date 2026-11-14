package kpprivacy

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestSyntheticManifest_noTrustedRefIgnoresWorkingTree(t *testing.T) {
	repo := t.TempDir()
	manifest := `["testdata/kp235_probe.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	globs, err := manifestLoaderFor(repo, "", false).LoadSyntheticGlobs()
	if err != nil {
		t.Fatal(err)
	}
	if globs != nil {
		t.Fatalf("globs %v want nil without trusted ref", globs)
	}
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, repo, testHeadSHA, globs)
	if err != nil {
		t.Fatal(err)
	}
	if strings.HasSuffix(findings[0].RuleID, ".synthetic") {
		t.Fatalf("must not silence without trusted ref: %q", findings[0].RuleID)
	}
}

func TestSyntheticManifest_devFlagReadsWorkingTree(t *testing.T) {
	repo := t.TempDir()
	manifest := `["testdata/kp235_probe.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	globs, err := manifestLoaderFor(repo, "", true).LoadSyntheticGlobs()
	if err != nil {
		t.Fatal(err)
	}
	if len(globs) != 1 || globs[0] != "testdata/kp235_probe.csv" {
		t.Fatalf("globs %v", globs)
	}
}

func TestValidateSyntheticGlobs_rejectsBracketPattern(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"testdata/[^x][^x][^x]"})
	if err == nil {
		t.Fatal("expected error for bracket entry")
	}
}

func TestValidateSyntheticGlobs_rejectsQuestionMark(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"testdata/a?b.csv"})
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestPathMatchesSyntheticGlobs_exactOnly(t *testing.T) {
	globs := []string{"testdata/kp235_probe.csv"}
	if pathMatchesSyntheticGlobs("testdata/a/b", globs) {
		t.Fatal("bracket-style path must not match")
	}
}

func TestTrustedRefManifest_contentSwapNotExempt(t *testing.T) {
	repo, trustedRef := initRepoWithManifestAtRef(t)
	csvPath := filepath.Join(repo, "testdata", "a.csv")
	if err := os.WriteFile(csvPath, []byte("real-pii-data\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	globs, err := manifestLoaderFor(repo, trustedRef, false).LoadSyntheticGlobs()
	if err != nil {
		t.Fatal(err)
	}
	if len(globs) != 0 {
		t.Fatalf("changed file must not be exempt: globs %v", globs)
	}
	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, repo, testHeadSHA, globs)
	if err != nil {
		t.Fatal(err)
	}
	if strings.HasSuffix(findings[0].RuleID, ".synthetic") {
		t.Fatal("swapped content must not be synthetic")
	}
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion: "1.2", Repo: "org/r", Mission: "code-security",
		BaseSHA: trustedRef, HeadSHA: testHeadSHA, Scope: "diff",
		InstructionsDigest: strings.Repeat("b", 64),
		Tools:              []kpreceipt.ToolRecord{{Name: ToolName, Coverage: kpreceipt.CoverageCompleted}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings:            kpreceipt.Timings{StartedAt: "2026-09-26T00:00:00Z", FinishedAt: "2026-09-26T00:00:01Z"},
		Findings:           findings,
	}
	if len(receipt.ActiveFindings()) != 1 {
		t.Fatalf("active %d want 1", len(receipt.ActiveFindings()))
	}
}

func initRepoWithManifestAtRef(t *testing.T) (repo string, trustedRef string) {
	repo = t.TempDir()
	git(t, repo, "init")
	git(t, repo, "config", "user.email", "kp@test.invalid")
	git(t, repo, "config", "user.name", "kp-test")
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("synthetic-only\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", ".")
	git(t, repo, "commit", "-m", "data")
	manifest := `["testdata/a.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", syntheticManifestName)
	git(t, repo, "commit", "-m", "manifest")
	trustedRef = strings.TrimSpace(string(gitOut(t, repo, "rev-parse", "HEAD")))
	return repo, trustedRef
}

func TestRunPrivacyAdapter_devFlagSetsDiagnostic(t *testing.T) {
	repo := t.TempDir()
	manifest := `["testdata/a.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	stub := writeScanCapableStub(t)
	l1Stub := []byte(`{"contract_version":"1.0.0","kind":"metadata_manifest","plane":"L1","findings":[]}`)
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
	if res.Tool.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q", res.Tool.Coverage)
	}
	if !strings.Contains(res.Diagnostic, "--dev-trust-working-tree-manifest") {
		t.Fatalf("diagnostic %q", res.Diagnostic)
	}
}
