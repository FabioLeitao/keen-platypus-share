package kpadapter

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const zizmorWorkflow = `name: ci
on: push
jobs:
  t:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
`

func TestMaterializeTrustedZizmorConfig_refusesSymbolic(t *testing.T) {
	if _, err := MaterializeTrustedZizmorConfig(t.TempDir(), "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
}

func TestZizmorE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	bin := findScanner(t, "zizmor", filepath.Join(os.Getenv("HOME"), ".local", "bin", "zizmor"), "KP_REQUIRE_ZIZMOR")
	repo := t.TempDir()
	if err := os.MkdirAll(filepath.Join(repo, ".github", "workflows"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".github", "workflows", "ci.yml"), []byte(zizmorWorkflow), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	runGit(t, repo, "add", ".github/workflows/ci.yml")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "zizmor.yml"), []byte("rules:\n  unpinned-uses:\n    disable: true\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	cfg, err := MaterializeTrustedZizmorConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if !cfg.NoConfig || cfg.ConfigPath != "" {
		t.Fatalf("base has no zizmor.yml: %+v", cfg)
	}
	bare := buildZizmorArgs(".github/workflows", "", false)
	if containsStr(zizmorIdents(t, bin, repo, bare), "unpinned-uses") {
		t.Fatal("hostile zizmor.yml did not silence the control")
	}
	trusted := buildZizmorArgs(".github/workflows", cfg.ConfigPath, cfg.NoConfig)
	if !containsStr(trusted, "--no-config") {
		t.Fatalf("buildZizmorArgs missing --no-config: %v", trusted)
	}
	if !containsStr(zizmorIdents(t, bin, repo, trusted), "unpinned-uses") {
		t.Fatal("base --no-config did not restore unpinned-uses")
	}
}

func zizmorIdents(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	out, err := cmd.Output()
	if err != nil {
		t.Fatalf("zizmor: %v\n%s", err, out)
	}
	var rows []struct {
		Ident string `json:"ident"`
	}
	if err := json.Unmarshal(out, &rows); err != nil {
		t.Fatalf("zizmor json: %v\n%s", err, out)
	}
	idents := make([]string, 0, len(rows))
	for _, row := range rows {
		idents = append(idents, row.Ident)
	}
	return idents
}
