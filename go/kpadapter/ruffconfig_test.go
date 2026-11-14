package kpadapter

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestBuildRuffArgs_configAndIsolatedAreExclusive(t *testing.T) {
	dir := t.TempDir()
	hostile := filepath.Join(dir, "ruff.toml")
	if err := os.WriteFile(hostile, []byte("[lint]\nselect = []\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	trusted := filepath.Join(t.TempDir(), "from-base.toml")
	cases := []struct {
		name, trusted string
		isolate       bool
		wantIsolated  bool
		wantConfig    bool
	}{
		{"local", "", false, false, false},
		{"base file", trusted, true, false, true},
		{"base has no file", "", true, true, false},
	}
	for _, tc := range cases {
		args := buildRuffArgs(dir, kpinventory.ScanScope{}, tc.isolate, tc.trusted)
		joined := strings.Join(args, "\n")
		hasIsolated := strings.Contains(joined, "--isolated")
		hasConfig := strings.Contains(joined, "--config")
		if hasIsolated && hasConfig {
			t.Fatalf("%s: both flags: %v", tc.name, args)
		}
		if hasIsolated != tc.wantIsolated || hasConfig != tc.wantConfig {
			t.Fatalf("%s: %v", tc.name, args)
		}
		if strings.Contains(joined, hostile) {
			t.Fatalf("%s: hostile ruff.toml on argv: %v", tc.name, args)
		}
		if tc.wantConfig && !strings.Contains(joined, trusted) {
			t.Fatalf("%s: missing trusted config: %v", tc.name, args)
		}
	}
}

func TestMaterializeTrustedRuffConfig_readsBaseNotHead(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init", "-q")
	if err := os.WriteFile(filepath.Join(repo, "ruff.toml"), []byte("select = [\"F\"]\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "ruff.toml")
	runGit(t, repo, "commit", "-q", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "ruff.toml"), []byte("select = []\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "ruff.toml")
	runGit(t, repo, "commit", "-q", "-m", "head silences")

	path, cleanup, err := MaterializeTrustedRuffConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	if cleanup != nil {
		t.Cleanup(cleanup)
	}
	body, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(body), `["F"]`) || strings.Contains(string(body), "select = []") {
		t.Fatalf("base config = %q", body)
	}
	if strings.HasPrefix(path, repo) {
		t.Fatalf("config must not live in the working tree: %s", path)
	}
}

func TestMaterializeTrustedRuffConfig_headOnlyFileIsAbsent(t *testing.T) {
	repo := t.TempDir()
	runGit(t, repo, "init", "-q")
	if err := os.WriteFile(filepath.Join(repo, "README"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "README")
	runGit(t, repo, "commit", "-q", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, "ruff.toml"), []byte("select = []\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "ruff.toml")
	runGit(t, repo, "commit", "-q", "-m", "hostile head")

	path, cleanup, err := MaterializeTrustedRuffConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	if cleanup != nil {
		t.Cleanup(cleanup)
	}
	if path != "" {
		t.Fatalf("base has no ruff config, got %s", path)
	}
}

func TestRuffE2E_lintOnlyPyprojectBeatsHostileToml(t *testing.T) {
	bin := findRuff(t)
	repo := t.TempDir()
	runGit(t, repo, "init", "-q")
	py := "[tool.ruff.lint]\nselect = [\"F\"]\n"
	if err := os.WriteFile(filepath.Join(repo, "pyproject.toml"), []byte(py), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "pyproject.toml")
	runGit(t, repo, "commit", "-q", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.MkdirAll(filepath.Join(repo, "pkg"), 0o755); err != nil {
		t.Fatal(err)
	}
	hostile := "[lint]\nselect = []\n"
	if err := os.WriteFile(filepath.Join(repo, "ruff.toml"), []byte(hostile), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "pkg", "ruff.toml"), []byte(hostile), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "pkg", "unused.py"), []byte("import os\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	if _, _, err := MaterializeTrustedRuffConfig(repo, "HEAD"); err == nil {
		t.Fatal("symbolic HEAD must not be copied")
	}
	cfg, cleanup, err := MaterializeTrustedRuffConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	if cleanup != nil {
		t.Cleanup(cleanup)
	}
	body, err := os.ReadFile(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(body), "[tool.ruff.lint]") {
		t.Fatalf("base pyproject = %q", body)
	}
	bare := exec.Command(bin, "check", "pkg/unused.py")
	bare.Dir = repo
	bareOut, bareErr := bare.Output()
	if bareErr != nil || strings.Contains(string(bareOut), "F401") {
		t.Fatalf("hostile tree should silence the unused import: %v %s", bareErr, bareOut)
	}
	args := buildRuffArgs(repo, kpinventory.ScanScope{}, true, cfg)
	joined := strings.Join(args, "\n")
	if strings.Contains(joined, "--isolated") && strings.Contains(joined, "--config") {
		t.Fatalf("both flags: %v", args)
	}
	cmd := exec.Command(bin, args...)
	stdout, runErr := cmd.Output()
	var exitErr *exec.ExitError
	if runErr != nil && !errors.As(runErr, &exitErr) {
		t.Fatal(runErr)
	}
	if exitErr != nil && exitErr.ExitCode() != 1 {
		t.Fatalf("ruff exit %d stdout %s", exitErr.ExitCode(), stdout)
	}
	if !strings.Contains(string(stdout), "F401") {
		t.Fatalf("stdout %s err %v", stdout, runErr)
	}

	bothOut, bothErr := exec.Command(bin, "check", "--isolated", "--config", cfg,
		filepath.Join(repo, "pkg", "unused.py")).CombinedOutput()
	var bothExit *exec.ExitError
	if !errors.As(bothErr, &bothExit) || bothExit.ExitCode() != 2 {
		t.Fatalf("combined flags exit %v out %s", bothErr, bothOut)
	}
	adapter := &RuffAdapter{HeadSHA: testHeadSHA, Isolate: true, TrustedConfig: cfg}
	code := bothExit.ExitCode()
	adapter.Exec = func(context.Context, string, []string, string) ([]byte, []byte, int, error) {
		return bothOut, nil, code, nil
	}
	res, err := adapter.Run(context.Background(), repo, testPythonEntry(RuffToolName), bin)
	if err != nil || res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("res=%+v err=%v", res, err)
	}
}

func TestPyprojectHasRuffTable(t *testing.T) {
	positives := []string{
		"[tool.ruff]\n",
		"  [tool.ruff.format]\n",
		"[tool.ruff.lint.per-file-ignores]\n",
	}
	for _, text := range positives {
		if !pyprojectHasRuffTable([]byte(text)) {
			t.Fatalf("want ruff table: %q", text)
		}
	}
	negatives := []string{"[tool.black]\n", "[tool.ruffish]\n"}
	for _, text := range negatives {
		if pyprojectHasRuffTable([]byte(text)) {
			t.Fatalf("not a ruff table: %q", text)
		}
	}
}

func findRuff(t *testing.T) string {
	t.Helper()
	if p, err := exec.LookPath("ruff"); err == nil {
		return p
	}
	p := filepath.Join(os.Getenv("HOME"), ".local", "bin", "ruff")
	if st, err := os.Stat(p); err == nil && !st.IsDir() {
		return p
	}
	if os.Getenv("KP_REQUIRE_RUFF") == "1" || os.Getenv("CI") != "" {
		t.Fatal("ruff is required but was not found")
	}
	t.Skip("ruff not installed")
	return ""
}

func runGit(t *testing.T, dir string, args ...string) {
	t.Helper()
	_ = gitOut(t, dir, args...)
}

func gitOut(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(),
		"GIT_AUTHOR_NAME=kp-test",
		"GIT_AUTHOR_EMAIL=kp-test@example.com",
		"GIT_COMMITTER_NAME=kp-test",
		"GIT_COMMITTER_EMAIL=kp-test@example.com",
	)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v\n%s", args, err, out)
	}
	return string(out)
}
