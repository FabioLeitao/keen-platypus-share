package kpadapter

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// 5.51 (keen-platypus#543): with safe.bareRepository=explicit in the git config
// that gitleaks reads, git refuses the bare clone and gitleaks 8.30.1 still
// exits 0 with an empty report. Measured stderr of that run (colours removed):
const gitleaksBareRefusalStderr = "1:00PM ERR [git] fatal: cannot use bare repository '/tmp/kp-gitleaks-bare-1/repo.git' (safe.bareRepository is 'explicit')\n" +
	"1:00PM ERR error=\"stderr is not empty\"\n" +
	"1:00PM INF 0 commits scanned.\n" +
	"1:00PM INF no leaks found\n"

// hostileGitHome points HOME at a private dir whose .gitconfig refuses implicit
// bare repositories, for this test only. GIT_CONFIG_GLOBAL is unset so the
// file under HOME is the one git reads.
func hostileGitHome(t *testing.T) {
	t.Helper()
	home := t.TempDir()
	if err := os.WriteFile(filepath.Join(home, ".gitconfig"), []byte("[safe]\n\tbareRepository = explicit\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	t.Setenv("GIT_CONFIG_GLOBAL", "")
	if err := os.Unsetenv("GIT_CONFIG_GLOBAL"); err != nil {
		t.Fatal(err)
	}
}

// fixtureSecretRepo is a one-commit repo with a kp-fixture token and the rule
// file that finds it.
func fixtureSecretRepo(t *testing.T) (repo, cfg, head string) {
	t.Helper()
	repo = t.TempDir()
	runGit(t, repo, "init")
	runGit(t, repo, "config", "user.email", "kp-test@example.com")
	runGit(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "note.txt"), []byte("note kp-fixture-token-abcdefgh\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	runGit(t, repo, "add", "note.txt")
	runGit(t, repo, "commit", "-m", "base")
	cfg = filepath.Join(t.TempDir(), "gitleaks.toml")
	if err := os.WriteFile(cfg, []byte(gitleaksFixtureRule), 0o600); err != nil {
		t.Fatal(err)
	}
	return repo, cfg, strings.TrimSpace(gitOut(t, repo, "rev-parse", "HEAD"))
}

// inheritedEnvExec runs the tool with the test process environment, so git
// inside gitleaks reads the hostile HOME. It stands for any git refusal the
// scrubbed environment does not prevent.
func inheritedEnvExec(ctx context.Context, bin string, args []string, dir string) ([]byte, []byte, int, error) {
	cmd := exec.CommandContext(ctx, bin, args...)
	cmd.Dir = dir
	var so, se bytes.Buffer
	cmd.Stdout, cmd.Stderr = &so, &se
	err := cmd.Run()
	if ee, ok := err.(*exec.ExitError); ok {
		return so.Bytes(), se.Bytes(), ee.ExitCode(), nil
	}
	return so.Bytes(), se.Bytes(), 0, err
}

// D5.51: git refused inside a real gitleaks run; the adapter must not report a clean scan.
func TestGitleaksAdapter_D551_gitRefusalIsNotCompleted(t *testing.T) {
	gl := findPinnedGitleaks(t)
	hostileGitHome(t)
	repo, cfg, head := fixtureSecretRepo(t)
	a := &GitleaksAdapter{HeadSHA: head, ConfigPath: cfg, Exec: inheritedEnvExec}
	res, err := a.Run(context.Background(), repo, testGitleaksEntry(), gl)
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
		t.Fatalf("git refusal reported as coverage %q with %d findings (fail-open)", res.Coverage, len(res.Findings))
	}
	if !strings.Contains(res.CoverageReason, "git") {
		t.Fatalf("reason %q does not name the git failure", res.CoverageReason)
	}
}

// D5.51: the same refusal, replayed from the measured stderr, with exit 0 and with exit 1.
func TestGitleaksAdapter_D551_gitStderrFailsTheScan(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "gitleaks", "sample_report.json"))
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name   string
		stdout []byte
		code   int
	}{
		{"exit0-empty", []byte("[]\n"), 0},
		{"exit1-findings", raw, 1},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			a := &GitleaksAdapter{HeadSHA: testHeadSHA}
			a.Exec = func(_ context.Context, _ string, args []string, _ string) ([]byte, []byte, int, error) {
				switch {
				case len(args) == 1 && args[0] == "version":
					return []byte("8.30.1\n"), nil, 0, nil
				case len(args) == 1 && args[0] == "--help":
					return []byte("  git         scan git repositories\n"), nil, 0, nil
				}
				return tc.stdout, []byte(gitleaksBareRefusalStderr), tc.code, nil
			}
			res, err := a.Run(context.Background(), ".", testGitleaksEntry(), "/bin/gitleaks")
			if err != nil {
				t.Fatal(err)
			}
			if res.Coverage != kpreceipt.CoverageFailed || len(res.Findings) != 0 {
				t.Fatalf("coverage %q findings %d, want failed and none", res.Coverage, len(res.Findings))
			}
			if !strings.Contains(res.CoverageReason, "git") {
				t.Fatalf("reason %q", res.CoverageReason)
			}
		})
	}
}

// D5.51 characterization: the production exec scrubs the git config, so a
// hostile HOME does not reach git and the base rule still finds the token.
// Green before and after the 5.51 fix.
func TestGitleaksAdapter_D551_defaultExecIgnoresHostileHome(t *testing.T) {
	gl := findPinnedGitleaks(t)
	hostileGitHome(t)
	repo, cfg, head := fixtureSecretRepo(t)
	a := &GitleaksAdapter{HeadSHA: head, ConfigPath: cfg}
	res, err := a.Run(context.Background(), repo, testGitleaksEntry(), gl)
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted || len(res.Findings) != 1 {
		t.Fatalf("coverage %q reason %q findings %d", res.Coverage, res.CoverageReason, len(res.Findings))
	}
	if !strings.HasPrefix(res.Findings[0].RuleID, "kp-fixture@") {
		t.Fatalf("rule %q", res.Findings[0].RuleID)
	}
}
