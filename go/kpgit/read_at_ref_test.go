package kpgit

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestReadFileAtRef_rejectsHostileRefBeforeGit(t *testing.T) {
	repo := initMinimalGitRepo(t)
	target := filepath.Join(t.TempDir(), "git-at-ref-evil-output")
	cases := []string{
		"--output=" + target,
		"-h",
		"--help",
		"a b",
		"",
	}
	for _, ref := range cases {
		_, err := ReadFileAtRef(repo, ref, "testdata/a.csv")
		if err == nil {
			t.Fatalf("ref %q should be rejected", ref)
		}
		if _, statErr := os.Stat(target); statErr == nil {
			t.Fatalf("ref %q must not create output file %s", ref, target)
		}
	}
	_, err := ReadFileAtRef(repo, "main\x0a", "testdata/a.csv")
	if err == nil {
		t.Fatal("newline ref should be rejected")
	}
}

func TestReadFileAtRef_rejectsRefWithColon(t *testing.T) {
	repo := initMinimalGitRepo(t)
	_, err := ReadFileAtRef(repo, "HEAD:evil", "README")
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestReadFileAtRef_rejectsDotDotPath(t *testing.T) {
	repo := initMinimalGitRepo(t)
	head := gitRevParse(t, repo, "HEAD")
	_, err := ReadFileAtRef(repo, head, "../outside")
	if err == nil {
		t.Fatal("expected path error")
	}
}

func TestReadFileAtRef_missingAtRefLocalePtBR(t *testing.T) {
	t.Setenv("LC_ALL", "pt_BR.UTF-8")
	t.Setenv("LANG", "pt_BR.UTF-8")
	repo := initMinimalGitRepo(t)
	head := gitRevParse(t, repo, "HEAD")
	data, err := ReadFileAtRef(repo, head, "missing-file.txt")
	if !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("err %v data %q", err, data)
	}
}

func TestReadFileAtRef_readsPresentFileLocalePtBR(t *testing.T) {
	t.Setenv("LC_ALL", "pt_BR.UTF-8")
	repo := initMinimalGitRepo(t)
	want := "manifest-body\n"
	if err := os.WriteFile(filepath.Join(repo, "testdata", "m.txt"), []byte(want), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", "testdata/m.txt")
	git(t, repo, "commit", "-m", "manifest")
	head := gitRevParse(t, repo, "HEAD")
	data, err := ReadFileAtRef(repo, head, "testdata/m.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != want {
		t.Fatalf("data %q", data)
	}
}

func TestReadFileAtRef_rejectsOversizeBlob(t *testing.T) {
	repo := initMinimalGitRepo(t)
	dataDir := filepath.Join(repo, "testdata")
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		t.Fatal(err)
	}
	big := make([]byte, MaxReadBytes+1)
	bigPath := filepath.Join(dataDir, "oversize.bin")
	if err := os.WriteFile(bigPath, big, 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", "testdata/oversize.bin")
	git(t, repo, "commit", "-m", "big")
	head := gitRevParse(t, repo, "HEAD")
	got, err := ReadFileAtRef(repo, head, "testdata/oversize.bin")
	if err == nil {
		t.Fatalf("expected error, got %d bytes", len(got))
	}
	if !strings.Contains(err.Error(), "exceeds") {
		t.Fatalf("err %v", err)
	}
}

func initMinimalGitRepo(t *testing.T) string {
	repo := t.TempDir()
	git(t, repo, "init")
	git(t, repo, "config", "user.email", "kp@test.invalid")
	git(t, repo, "config", "user.name", "kp-test")
	if err := os.MkdirAll(filepath.Join(repo, "testdata"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "README"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", "README")
	git(t, repo, "commit", "-m", "init")
	return repo
}

func gitRevParse(t *testing.T, repo, ref string) string {
	out, err := exec.Command("git", "-C", repo, "rev-parse", ref).Output()
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(out))
}

func git(t *testing.T, dir string, args ...string) {
	cmd := exec.Command("git", "-C", dir)
	cmd.Args = append(cmd.Args, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v\n%s", args, err, out)
	}
}
