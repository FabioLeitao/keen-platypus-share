package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const kicsLatestQuery = "f45ea400-6bbe-4501-9fc7-1c3d75c32067"

func TestMaterializeTrustedKicsConfig_refusesSymbolic(t *testing.T) {
	if _, err := MaterializeTrustedKicsConfig(t.TempDir(), "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
}

func TestMaterializeTrustedKicsConfig_badCommitFailsClosed(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "Dockerfile"), []byte("FROM ubuntu:24.04\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "Dockerfile")
	runGit(t, repo, "commit", "-m", "base")
	if _, err := MaterializeTrustedKicsConfig(repo, "0123456789abcdef0123456789abcdef01234567"); err == nil {
		t.Fatal("a commit that is not in the repo must fail the copy")
	}
}

func TestBuildKicsArgs_excludeGitignoreAndOptionalConfig(t *testing.T) {
	with := strings.Join(buildKicsArgs("/tmp/out", "", true), " ")
	if !strings.Contains(with, "--exclude-gitignore") || strings.Contains(with, "--config") {
		t.Fatalf("armed without a base file: %s", with)
	}
	cfg := strings.Join(buildKicsArgs("/tmp/out", "/tmp/kp.yaml", true), " ")
	if !strings.Contains(cfg, "--config /tmp/kp.yaml") || !strings.Contains(cfg, "--exclude-gitignore") {
		t.Fatalf("armed with a base file: %s", cfg)
	}
	plain := strings.Join(buildKicsArgs("/tmp/out", "", false), " ")
	if strings.Contains(plain, "--exclude-gitignore") || strings.Contains(plain, "--config") {
		t.Fatalf("unarmed args: %s", plain)
	}
}

func TestMaterializeTrustedKicsConfig_readsBaseNotHead(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "kics-config.yaml"), []byte("exclude-queries:\n  - b03a748a-542d-44f4-bb86-9199ab4fd2d5\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "kics-config.yaml")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "kics-config.yaml"), []byte("exclude-queries:\n  - "+kicsLatestQuery+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedKicsConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	body, err := os.ReadFile(cfg.ConfigPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(body), kicsLatestQuery) || !strings.Contains(string(body), "b03a748a") {
		t.Fatalf("config is not the base file: %q", body)
	}
}

func TestKicsE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	bin := findScanner(t, "kics", "", "KP_REQUIRE_KICS")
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
	if err := os.WriteFile(filepath.Join(repo, ".gitignore"), []byte("Dockerfile\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "kics-config.yaml"), []byte("exclude-queries:\n  - "+kicsLatestQuery+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedKicsConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if cfg.ConfigPath != "" {
		t.Fatal("base has no kics config")
	}
	outBare := t.TempDir()
	bare := kicsQueryIDs(t, bin, repo, buildKicsArgs(outBare, "", false))
	if containsStr(bare, kicsLatestQuery) {
		t.Fatalf("gitignore did not hide the Dockerfile: %v", bare)
	}
	outTrusted := t.TempDir()
	trusted := kicsQueryIDs(t, bin, repo, buildKicsArgs(outTrusted, cfg.ConfigPath, true))
	if !containsStr(trusted, kicsLatestQuery) {
		t.Fatalf("--exclude-gitignore did not restore the query: %v", trusted)
	}
	outControl := t.TempDir()
	control := kicsQueryIDs(t, bin, repo, buildKicsArgs(outControl, filepath.Join(repo, "kics-config.yaml"), true))
	if containsStr(control, kicsLatestQuery) {
		t.Fatalf("--config did not drop the query: %v", control)
	}
}

func kicsQueryIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil {
		if _, ok := err.(*exec.ExitError); !ok {
			t.Fatalf("kics: %v\n%s", err, out)
		}
	}
	report := ""
	for _, arg := range args {
		if strings.HasPrefix(arg, "/") {
			candidate := filepath.Join(arg, "results.json")
			if st, statErr := os.Stat(candidate); statErr == nil && !st.IsDir() {
				report = candidate
			}
		}
	}
	if report == "" {
		t.Fatalf("kics wrote no results.json\n%s", out)
	}
	raw, err := os.ReadFile(report)
	if err != nil {
		t.Fatal(err)
	}
	var doc kicsReport
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatalf("kics json: %v\n%s", err, raw)
	}
	ids := make([]string, 0, len(doc.Queries))
	for _, q := range doc.Queries {
		ids = append(ids, q.QueryID)
	}
	return ids
}
