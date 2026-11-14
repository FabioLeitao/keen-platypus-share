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

func TestMaterializeTrustedTrivyConfig_refusesSymbolic(t *testing.T) {
	if _, err := MaterializeTrustedTrivyConfig(t.TempDir(), "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
}

func TestMaterializeTrustedTrivyConfig_badCommitFailsClosed(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile"), []byte("FROM ubuntu:24.04\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "Dockerfile")
	runGit(t, repo, "commit", "-m", "base")
	if _, err := MaterializeTrustedTrivyConfig(repo, "0123456789abcdef0123456789abcdef01234567"); err == nil {
		t.Fatal("a commit that is not in the repo must fail the copy")
	}
}

func TestBuildTrivyConfigArgs_isolatePassesEmptyDisable(t *testing.T) {
	args := buildTrivyConfigArgs(kpinventory.ScanScope{}, true, "", "")
	if !flagValue(args, "--config", "") || !flagValue(args, "--ignorefile", "") {
		t.Fatalf("isolate argv: %q", args)
	}
	plain := buildTrivyConfigArgs(kpinventory.ScanScope{}, false, "", "")
	if containsStr(plain, "--config") || containsStr(plain, "--ignorefile") {
		t.Fatalf("unarmed argv: %q", plain)
	}
}

func TestMaterializeTrustedTrivyConfig_readsBaseNotHead(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "trivy.yaml"), []byte("severity:\n  - HIGH\n  - CRITICAL\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".trivyignore"), []byte("DS-0026\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "trivy.yaml", ".trivyignore")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "trivy.yaml"), []byte("scan:\n  skip-files:\n    - Dockerfile\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".trivyignore"), []byte("DS-0002\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedTrivyConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if !cfg.Isolate {
		t.Fatal("isolate was not set")
	}
	body, err := os.ReadFile(cfg.ConfigPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(body), "skip-files") || !strings.Contains(string(body), "CRITICAL") {
		t.Fatalf("config is not the base file: %q", body)
	}
	ignore, err := os.ReadFile(cfg.IgnorePath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(ignore), "DS-0002") || !strings.Contains(string(ignore), "DS-0026") {
		t.Fatalf("ignore is not the base file: %q", ignore)
	}
}

func TestTrivyE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	bin := findScanner(t, "trivy", "", "KP_REQUIRE_TRIVY")
	repo := t.TempDir()
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile"), []byte("FROM ubuntu:latest\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	runGit(t, repo, "add", "Dockerfile")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "trivy.yaml"), []byte("scan:\n  skip-files:\n    - Dockerfile\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".trivyignore"), []byte("DS-0002\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedTrivyConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	bare := trivyIDs(t, bin, repo, buildTrivyConfigArgs(kpinventory.ScanScope{}, false, "", ""))
	if containsStr(bare, "DS-0002") {
		t.Fatalf("hostile files did not change the control: %v", bare)
	}
	trusted := trivyIDs(t, bin, repo, buildTrivyConfigArgs(kpinventory.ScanScope{}, cfg.Isolate, cfg.ConfigPath, cfg.IgnorePath))
	if !containsStr(trusted, "DS-0002") || !containsStr(trusted, "DS-0001") {
		t.Fatalf("base disable did not restore the findings: %v", trusted)
	}
}

func trivyIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		if _, ok := err.(*exec.ExitError); !ok || len(out) == 0 {
			t.Fatalf("trivy: %v\n%s", err, out)
		}
	}
	var doc trivyReport
	if err := json.Unmarshal(trimJSONStdout(out), &doc); err != nil {
		t.Fatalf("trivy json: %v\n%s", err, out)
	}
	var ids []string
	for _, res := range doc.Results {
		for _, m := range res.Misconfigurations {
			ids = append(ids, m.ID)
		}
	}
	return ids
}

func flagValue(args []string, flag, want string) bool {
	for i := 0; i < len(args)-1; i++ {
		if args[i] == flag && args[i+1] == want {
			return true
		}
	}
	return false
}
