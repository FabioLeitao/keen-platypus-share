package kpcodesecurity

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpadapter"
)

func TestSymbolicBaseRefResolvesBeforeRuffConfig(t *testing.T) {
	repo := t.TempDir()
	gitIn(t, repo, "init", "-q")
	py := "[tool.ruff.lint]\nselect = [\"F\"]\n"
	if err := os.WriteFile(filepath.Join(repo, "pyproject.toml"), []byte(py), 0o644); err != nil {
		t.Fatal(err)
	}
	gitIn(t, repo, "add", "pyproject.toml")
	gitIn(t, repo, "commit", "-q", "-m", "base")
	base := strings.TrimSpace(gitInOut(t, repo, "rev-parse", "HEAD"))
	gitIn(t, repo, "branch", "topicbase")
	if err := os.WriteFile(filepath.Join(repo, "ruff.toml"), []byte("[lint]\nselect = []\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	gitIn(t, repo, "add", "ruff.toml")
	gitIn(t, repo, "commit", "-q", "-m", "head silences")

	if _, _, err := kpadapter.MaterializeTrustedRuffConfig(repo, "topicbase"); err == nil {
		t.Fatal("symbolic ref must not reach the ruff config copy")
	}
	snap, err := SnapshotFromGit(repo, "topicbase", "digest")
	if err != nil {
		t.Fatal(err)
	}
	if snap.BaseSHA != base {
		t.Fatalf("resolved %s want %s", snap.BaseSHA, base)
	}
	path, cleanup, err := kpadapter.MaterializeTrustedRuffConfig(repo, snap.BaseSHA)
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
	if !strings.Contains(string(body), "[tool.ruff.lint]") || strings.Contains(string(body), "select = []") {
		t.Fatalf("config from %s = %q", snap.BaseSHA, body)
	}
}

func gitIn(t *testing.T, dir string, args ...string) {
	t.Helper()
	_ = gitInOut(t, dir, args...)
}

func gitInOut(t *testing.T, dir string, args ...string) string {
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
