package kpcodesecurity

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
)

func TestRun_gitScopeExcludesIgnoredPythonFromInventory(t *testing.T) {
	root := t.TempDir()
	initScopeTestRepo(t, root)
	doc, err := kpinventory.InventoryWithOpts(root, kpinventory.InventoryOpts{})
	if err != nil {
		t.Fatal(err)
	}
	for _, sig := range doc.Signals {
		for _, p := range sig.Paths {
			if strings.HasPrefix(p, ".venv/") || strings.HasPrefix(p, "private/") {
				t.Fatalf("signal path in ignored dir: %s", p)
			}
		}
	}
	scope, err := kpinventory.ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	if scope.Contains(".venv/trigger.py") {
		t.Fatal("scope must exclude .venv")
	}
}

func TestRun_resolveScope_untrackedNotIgnoredIncluded(t *testing.T) {
	root := t.TempDir()
	initScopeTestRepo(t, root)
	scope, err := kpinventory.ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	if !scope.Contains("fresh.py") {
		t.Fatal("untracked not ignored must be in scope")
	}
}

func initScopeTestRepo(t *testing.T, root string) {
	if err := os.WriteFile(filepath.Join(root, "tracked.py"), []byte("x=1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "fresh.py"), []byte("y=2\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, ".venv"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".venv", "trigger.py"), []byte("eval('x')\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(root, "private"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "private", "leak.sh"), []byte("#!/bin/sh\necho $1\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte(".venv/\nprivate/\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{
		{"init", "-q"},
		{"config", "user.email", "kp@test.invalid"},
		{"config", "user.name", "kp-test"},
		{"add", "tracked.py", ".gitignore"},
		{"commit", "-q", "-m", "init"},
	} {
		argv := append([]string{"-C", root}, args...)
		if err := exec.Command("git", argv...).Run(); err != nil {
			t.Fatalf("git %v: %v", args, err)
		}
	}
}

func TestRun_scopeSummaryLine(t *testing.T) {
	root := t.TempDir()
	initScopeTestRepo(t, root)
	scope, err := kpinventory.ResolveScanScope(root, false)
	if err != nil {
		t.Fatal(err)
	}
	line := scope.SummaryLine()
	if !strings.Contains(line, "scan_scope=") || !strings.Contains(line, "files=") {
		t.Fatalf("summary %q", line)
	}
	_ = context.Background()
}
