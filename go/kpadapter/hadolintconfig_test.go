package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func TestMaterializeTrustedHadolintConfig_refusesSymbolic(t *testing.T) {
	if _, err := MaterializeTrustedHadolintConfig(t.TempDir(), "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
}

func TestMaterializeTrustedHadolintConfig_badCommitFailsClosed(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile"), []byte("FROM ubuntu:24.04\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "Dockerfile")
	runGit(t, repo, "commit", "-m", "base")
	if _, err := MaterializeTrustedHadolintConfig(repo, "0123456789abcdef0123456789abcdef01234567"); err == nil {
		t.Fatal("a commit that is not in the repo must fail the copy")
	}
}

func TestBuildHadolintFindArgs_passesBaseConfigAndDropsPragma(t *testing.T) {
	_, args := buildHadolintFindArgs("/repo", "find", "hadolint", kpinventory.ScanScope{}, "/tmp/kp.yaml", true)
	joined := strings.Join(args, " ")
	if !strings.Contains(joined, "--config /tmp/kp.yaml") || !strings.Contains(joined, "--disable-ignore-pragma") {
		t.Fatalf("args: %s", joined)
	}
	_, plain := buildHadolintFindArgs("/repo", "find", "hadolint", kpinventory.ScanScope{}, "", false)
	plainJoined := strings.Join(plain, " ")
	if strings.Contains(plainJoined, "--config") || strings.Contains(plainJoined, "--disable-ignore-pragma") {
		t.Fatalf("unarmed args: %s", plainJoined)
	}
}

func TestMaterializeTrustedHadolintConfig_readsBaseNotHead(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, ".hadolint.yaml"), []byte("ignored:\n  - DL3006\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", ".hadolint.yaml")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, ".hadolint.yaml"), []byte("ignored:\n  - DL3007\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedHadolintConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	body, err := os.ReadFile(cfg.ConfigPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(body), "DL3007") || !strings.Contains(string(body), "DL3006") {
		t.Fatalf("config is not the base file: %q", body)
	}
}

func TestHadolintE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	bin := findScanner(t, "hadolint", "", "KP_REQUIRE_HADOLINT")
	repo := t.TempDir()
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile"), []byte("FROM ubuntu:latest\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile.pragma"), []byte("# hadolint ignore=DL3007\nFROM ubuntu:latest\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	runGit(t, repo, "add", "Dockerfile", "Dockerfile.pragma")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, ".hadolint.yaml"), []byte("ignored:\n  - DL3007\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedHadolintConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	findBin, err := exec.LookPath("find")
	if err != nil {
		t.Fatal(err)
	}
	_, bareArgs := buildHadolintFindArgs(repo, findBin, bin, kpinventory.ScanScope{}, "", false)
	bare := hadolintCodes(t, findBin, repo, bareArgs)
	if containsStr(bare, "DL3007") {
		t.Fatalf("hostile config and pragma did not silence the control: %v", bare)
	}
	_, trustedArgs := buildHadolintFindArgs(repo, findBin, bin, kpinventory.ScanScope{}, cfg.ConfigPath, true)
	trusted := hadolintCodes(t, findBin, repo, trustedArgs)
	if !containsStr(trusted, "DL3007") {
		t.Fatalf("base config did not restore DL3007: %v", trusted)
	}
}

func hadolintCodes(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if _, ok := err.(*exec.ExitError); !ok || len(out) == 0 {
			t.Fatalf("hadolint: %v\n%s", err, out)
		}
	}
	var rows []hadolintIssue
	if err := json.Unmarshal(trimJSONStdout(out), &rows); err != nil {
		t.Fatalf("hadolint json: %v\n%s", err, out)
	}
	codes := make([]string, 0, len(rows))
	for _, row := range rows {
		codes = append(codes, row.Code)
	}
	return codes
}
