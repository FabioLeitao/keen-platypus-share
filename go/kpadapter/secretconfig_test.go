package kpadapter

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func TestSemgrepExcludePatterns_negationAndInclude(t *testing.T) {
	pats, neg := semgrepExcludePatterns("# comment\n:include other\nfoo\n!neg\n")
	if !neg {
		t.Fatal("negation was dropped without a signal")
	}
	if !containsStr(pats, "foo") || containsStr(pats, "!neg") || containsStr(pats, ":include other") {
		t.Fatalf("patterns %v", pats)
	}
}

func TestSemgrepUnknownFlagIsNotACleanScan(t *testing.T) {
	bin := findScanner(t, "semgrep", "/usr/bin/semgrep", "KP_REQUIRE_SEMGREP")
	cmd := exec.Command(bin, "scan", "--metrics=off", "--disable-version-check", "--x-this-flag-does-not-exist", ".")
	cmd.Dir = t.TempDir()
	err := cmd.Run()
	ee, ok := err.(*exec.ExitError)
	if !ok || ee.ExitCode() < 2 {
		t.Fatalf("rejected flag exit, want >= 2: %v", err)
	}
}

func TestGitCloneBareArgs_noHardlinks(t *testing.T) {
	args := gitCloneBareArgs("repo", "dest.git")
	if !containsStr(args, "--no-hardlinks") || containsStr(args, "--local") {
		t.Fatalf("argv %v", args)
	}
	if len(args) < 3 || args[len(args)-3] != "--" {
		t.Fatalf("positionals must follow --: %v", args)
	}
}

func TestCloneBareRepo_crossDevice(t *testing.T) {
	home, err := os.UserHomeDir()
	if err != nil {
		t.Fatal(err)
	}
	srcParent, err := os.MkdirTemp(home, "kp-bare-src-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(srcParent) })
	repo := filepath.Join(srcParent, "repo")
	if err := os.Mkdir(repo, 0o700); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "note.txt"), []byte("plain\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "note.txt")
	runGit(t, repo, "commit", "-m", "base")
	srcDev, err := statDev(repo)
	if err != nil {
		t.Fatal(err)
	}
	dstDev, err := statDev(os.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if srcDev == dstDev {
		t.Skip("source and os.TempDir share a device; TestGitCloneBareArgs_noHardlinks covers the flag")
	}
	bare, cleanup, err := cloneBareRepo(context.Background(), repo)
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup()
	if _, err := os.Stat(filepath.Join(bare, "HEAD")); err != nil {
		t.Fatal(err)
	}
}

func statDev(path string) (uint64, error) {
	var st syscall.Stat_t
	if err := syscall.Stat(path, &st); err != nil {
		return 0, err
	}
	return uint64(st.Dev), nil
}

func TestCloneBareRepo_dashNameIsNotAnOption(t *testing.T) {
	parent := t.TempDir()
	t.Chdir(parent)
	// Relative name. Without the '--' before positionals, git treats this
	// as an option and the clone fails.
	const repo = "-kp-repo"
	if err := os.Mkdir(repo, 0o700); err != nil {
		t.Fatal(err)
	}
	runGit(t, "./"+repo, "init")
	runGit(t, "./"+repo, "config", "user.email", "kp-test@example.com")
	runGit(t, "./"+repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "note.txt"), []byte("plain\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, "./"+repo, "add", "note.txt")
	runGit(t, "./"+repo, "commit", "-m", "base")
	bare, cleanup, err := cloneBareRepo(context.Background(), repo)
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup()
	if _, err := os.Stat(filepath.Join(bare, "HEAD")); err != nil {
		t.Fatal(err)
	}
}

func TestSecretE2E_baseLeavesHostileConfigUnread(t *testing.T) {
	gl := findPinnedGitleaks(t)
	hostileGitHome(t) // 5.51: the host git config must not decide this test
	sg := findScanner(t, "semgrep", "/usr/bin/semgrep", "KP_REQUIRE_SEMGREP")
	repo := t.TempDir()
	rules := t.TempDir()
	if err := os.Mkdir(filepath.Join(rules, "rules"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(rules, "rules", "fixture.yml"), []byte(`
rules:
  - id: kp-fixture
    languages: [generic]
    severity: INFO
    message: fixture
    pattern: kp_fixture_marker
`), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "note.txt"), []byte("note kp-fixture-token-abcdefgh\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "sample.txt"), []byte("line kp_fixture_marker\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".gitleaks.toml"), []byte(gitleaksFixtureRule), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".semgrepignore"), []byte("other.txt\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "note.txt", "sample.txt", ".gitleaks.toml", ".semgrepignore")
	runGit(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(repo, ".gitleaks.toml"), []byte(gitleaksFixtureAllow), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".gitleaksignore"), []byte("note.txt:kp-fixture:1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".semgrepignore"), []byte("sample.txt\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := MaterializeTrustedSecretConfig(repo, "HEAD"); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
	cfg, err := MaterializeTrustedSecretConfig(repo, base)
	if err != nil {
		t.Fatal(err)
	}
	defer cfg.Cleanup()
	if !containsStr(cfg.SemgrepExcludes, "other.txt") || containsStr(cfg.SemgrepExcludes, "sample.txt") {
		t.Fatalf("base semgrep patterns: %v", cfg.SemgrepExcludes)
	}

	controlGL := gitleaksRuleIDs(t, gl, repo, []string{"git", ".", "--no-banner", "--report-format", "json", "--report-path", "-"})
	if containsStr(controlGL, "kp-fixture") {
		t.Fatalf("hostile gitleaks config did not silence the control: %v", controlGL)
	}
	bare, cleanup, err := cloneBareRepo(context.Background(), repo)
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup()
	trustedArgs := append(buildGitleaksArgs(), "-c", cfg.GitleaksConfig, "-i", cfg.GitleaksIgnore)
	cfgBody, err := os.ReadFile(cfg.GitleaksConfig)
	if err != nil {
		t.Fatal(err)
	}
	trustedGL := gitleaksRuleIDs(t, gl, bare, trustedArgs)
	if !containsStr(trustedGL, "kp-fixture") {
		t.Fatalf("base gitleaks config did not restore kp-fixture: %v\nconfig %q\nargs %v\nbare %s", trustedGL, cfgBody, trustedArgs, bare)
	}

	controlSG := semgrepPaths(t, sg, repo, []string{"scan", "--metrics=off", "--disable-version-check", "--json", "--config", filepath.Join(rules, "rules"), "."})
	if containsSubstr(controlSG, "sample.txt") {
		t.Fatalf("hostile .semgrepignore did not hide sample.txt: %v", controlSG)
	}
	sgArgs := buildSemgrepArgs(filepath.Join(rules, "rules"), kpinventory.ScanScope{}, true, cfg.SemgrepExcludes)
	if !containsStr(sgArgs, "--x-ignore-semgrepignore-files") || !containsStr(sgArgs, "--exclude=other.txt") {
		t.Fatalf("semgrep argv: %v", sgArgs)
	}
	sgArgs = append([]string{sgArgs[0], "--disable-version-check"}, sgArgs[1:]...)
	trustedSG := semgrepPaths(t, sg, repo, sgArgs)
	if !containsSubstr(trustedSG, "sample.txt") {
		t.Fatalf("base semgrep config did not restore sample.txt: %v", trustedSG)
	}
}

const gitleaksFixtureRule = `title = "fixture"
[[rules]]
id = "kp-fixture"
description = "fixture"
regex = '''kp-fixture-token-[a-z]{8}'''
`

const gitleaksFixtureAllow = `title = "fixture"
[[rules]]
id = "kp-fixture"
description = "fixture"
regex = '''kp-fixture-token-[a-z]{8}'''
[allowlist]
regexes = ['''kp-fixture-token-[a-z]{8}''']
`

func findPinnedGitleaks(t *testing.T) string {
	t.Helper()
	pin := filepath.Join("..", "..", "scripts", ".cache", "gitleaks")
	if abs, err := filepath.Abs(pin); err == nil {
		pin = abs
	}
	if st, err := os.Stat(pin); err == nil && !st.IsDir() {
		return pin
	}
	return findScanner(t, "gitleaks", pin, "KP_REQUIRE_GITLEAKS")
}

func eeStderr(err error) string {
	if ee, ok := err.(*exec.ExitError); ok {
		return string(ee.Stderr)
	}
	return ""
}

func gitleaksRuleIDs(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	// The environment of defaultToolExec: the host git config is not the
	// scanner's (5.51, #543: safe.bareRepository=explicit refused the bare clone).
	cmd.Env = scrubbedEnv(nil)
	out, err := cmd.Output()
	if err != nil {
		ee, ok := err.(*exec.ExitError)
		if !ok || ee.ExitCode() != 1 {
			t.Fatalf("gitleaks: %v\nstdout %s\nstderr %s", err, out, eeStderr(err))
		}
	}
	var rows []struct {
		RuleID string `json:"RuleID"`
	}
	if len(strings.TrimSpace(string(out))) == 0 {
		return nil
	}
	if err := json.Unmarshal(out, &rows); err != nil {
		t.Fatalf("gitleaks json: %v\n%s", err, out)
	}
	ids := make([]string, 0, len(rows))
	for _, row := range rows {
		ids = append(ids, row.RuleID)
	}
	return ids
}

func semgrepPaths(t *testing.T, bin, dir string, args []string) []string {
	t.Helper()
	cmd := exec.Command(bin, args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "SEMGREP_SEND_METRICS=off", "SEMGREP_VERSION_CHECK=0")
	out, err := cmd.Output()
	if err != nil {
		if ee, ok := err.(*exec.ExitError); !ok || ee.ExitCode() != 1 {
			t.Fatalf("semgrep: %v\n%s", err, out)
		}
	}
	var doc struct {
		Results []struct {
			Path string `json:"path"`
		} `json:"results"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		t.Fatalf("semgrep json: %v\n%s", err, out)
	}
	paths := make([]string, 0, len(doc.Results))
	for _, row := range doc.Results {
		paths = append(paths, row.Path)
	}
	return paths
}

func containsSubstr(list []string, want string) bool {
	for _, item := range list {
		if strings.Contains(item, want) {
			return true
		}
	}
	return false
}
