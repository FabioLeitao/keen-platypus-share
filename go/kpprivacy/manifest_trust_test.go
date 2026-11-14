package kpprivacy

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestMain(m *testing.M) {
	for _, kv := range os.Environ() {
		if name, _, ok := strings.Cut(kv, "="); ok && strings.HasPrefix(name, "GIT_") {
			os.Unsetenv(name)
		}
	}
	os.Exit(m.Run())
}

func TestTrustedRefManifest_ignoresWorkingTreeSilencing(t *testing.T) {
	repo, baseSHA := initRepoWithSyntheticManifestOnHead(t)
	manifest := `["testdata/a.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}

	globs, err := GitRefManifestSource{RepoRoot: repo, TrustedRef: baseSHA}.LoadSyntheticGlobs()
	if err != nil {
		t.Fatal(err)
	}
	if globs != nil {
		t.Fatalf("base ref globs %v want nil", globs)
	}

	wt, err := WorkingTreeManifestSource{RepoRoot: repo}.LoadSyntheticGlobs()
	if err != nil {
		t.Fatal(err)
	}
	if len(wt) != 1 {
		t.Fatalf("working tree globs %v", wt)
	}

	raw, err := os.ReadFile(filepath.Join("testdata", "l1", "kp235_probe.manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	findings, err := findingsFromL1(raw, repo, testHeadSHA, globs)
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 {
		t.Fatalf("findings %d", len(findings))
	}
	if strings.HasSuffix(findings[0].RuleID, ".synthetic") {
		t.Fatalf("trusted base must not silence: rule_id %q", findings[0].RuleID)
	}
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            baseSHA,
		HeadSHA:            testHeadSHA,
		Scope:              "diff",
		InstructionsDigest: strings.Repeat("b", 64),
		Tools: []kpreceipt.ToolRecord{{
			Name:     ToolName,
			Coverage: kpreceipt.CoverageCompleted,
		}},
		Egress: kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T00:00:00Z",
			FinishedAt: "2026-09-26T00:00:01Z",
		},
		Findings: findings,
	}
	if len(receipt.ActiveFindings()) != 1 {
		t.Fatalf("finding must gate: active %d", len(receipt.ActiveFindings()))
	}
}

func initRepoWithSyntheticManifestOnHead(t *testing.T) (repo string, baseSHA string) {
	repo = t.TempDir()
	git(t, repo, "init")
	git(t, repo, "config", "user.email", "kp@test.invalid")
	git(t, repo, "config", "user.name", "kp-test")
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dataDir, "a.csv"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", ".")
	git(t, repo, "commit", "-m", "base")
	baseSHA = strings.TrimSpace(string(gitOut(t, repo, "rev-parse", "HEAD")))
	manifest := `["testdata/a.csv"]`
	if err := os.WriteFile(filepath.Join(repo, syntheticManifestName), []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", syntheticManifestName)
	git(t, repo, "commit", "-m", "add manifest")
	return repo, baseSHA
}

func git(t *testing.T, dir string, args ...string) {
	if out, err := exec.Command("git", append([]string{"-C", dir}, args...)...).CombinedOutput(); err != nil {
		t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
	}
}

func gitOut(t *testing.T, dir string, args ...string) []byte {
	out, err := exec.Command("git", append([]string{"-C", dir}, args...)...).Output()
	if err != nil {
		t.Fatalf("git %s: %v", strings.Join(args, " "), err)
	}
	return out
}
