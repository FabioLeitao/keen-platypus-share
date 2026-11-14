package kpinventory

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func initGitRepo(t *testing.T, dir string) {
	cmds := [][]string{
		{"init", "-q"},
		{"config", "user.email", "kp@test.invalid"},
		{"config", "user.name", "kp-test"},
	}
	for _, args := range cmds {
		argv := append([]string{"-C", dir}, args...)
		if err := exec.Command("git", argv...).Run(); err != nil {
			t.Fatalf("git %v: %v", args, err)
		}
	}
}

func TestResolveScanScope_gitIgnoresVenvAndPrivate(t *testing.T) {
	root := t.TempDir()
	initGitRepo(t, root)
	if err := os.WriteFile(filepath.Join(root, "tracked.py"), []byte("x=1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, ".venv", "lib"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".venv", "bad.py"), []byte("eval('x')\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, "private"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "private", "secret.sh"), []byte("#!/bin/sh\necho $1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte(".venv/\nprivate/\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "new.py"), []byte("y=2\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := exec.Command("git", "-C", root, "add", "tracked.py", ".gitignore").Run(); err != nil {
		t.Fatal(err)
	}
	if err := exec.Command("git", "-C", root, "commit", "-q", "-m", "init").Run(); err != nil {
		t.Fatal(err)
	}

	scope, err := ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	if scope.Rule != ScanRuleGitTrackedUntracked {
		t.Fatalf("rule %q", scope.Rule)
	}
	if !scope.Contains("tracked.py") {
		t.Fatal("tracked.py missing")
	}
	if !scope.Contains("new.py") {
		t.Fatal("untracked-not-ignored new.py missing")
	}
	if scope.Contains(".venv/bad.py") || scope.Contains("private/secret.sh") {
		t.Fatal("ignored paths must not be in scope")
	}
	if len(scope.IgnoredDirPrefixes) < 1 {
		t.Fatalf("expected ignored dir prefixes, got %v", scope.IgnoredDirPrefixes)
	}
}

func TestWalkFromScope_gitDoesNotReadIgnoredVenv(t *testing.T) {
	root := t.TempDir()
	initGitRepo(t, root)
	if err := os.WriteFile(filepath.Join(root, "ok.py"), []byte("a=1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	venv := filepath.Join(root, ".venv")
	if err := os.MkdirAll(venv, 0o755); err != nil {
		t.Fatal(err)
	}
	big := strings.Repeat("x", 1<<20)
	if err := os.WriteFile(filepath.Join(venv, "huge.py"), []byte(big), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte(".venv/\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := exec.Command("git", "-C", root, "add", "ok.py", ".gitignore").Run(); err != nil {
		t.Fatal(err)
	}
	if err := exec.Command("git", "-C", root, "commit", "-q", "-m", "init").Run(); err != nil {
		t.Fatal(err)
	}
	scope, err := ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	report, err := WalkFromScope(root, scope)
	if err != nil {
		t.Fatal(err)
	}
	for _, f := range report.Files {
		if strings.HasPrefix(f, ".venv/") {
			t.Fatalf("walked ignored file %s", f)
		}
	}
}

func TestResolveScanScope_nonGitPrunesEnvDirs(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, ".venv"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".venv", "x.py"), []byte("eval(1)\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	scope, err := ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	if scope.Rule != ScanRuleNonGitEnvPruned {
		t.Fatalf("rule %q", scope.Rule)
	}
	if !scope.Contains("main.go") {
		t.Fatal("main.go missing")
	}
	if scope.Contains(".venv/x.py") {
		t.Fatal(".venv should be pruned outside git")
	}
}
