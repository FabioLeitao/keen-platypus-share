package kpgit

import (
	"os"
	"path/filepath"
	"testing"
)

func TestTrustedToolRejectsBinaryInsideRoot(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "git"), []byte("#!/bin/sh\n"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", root)
	if _, err := TrustedTool(root, "git"); err == nil {
		t.Fatal("git inside the target was accepted")
	}
}

func TestTrustedToolAcceptsSystemGit(t *testing.T) {
	root := t.TempDir()
	path, err := TrustedTool(root, "git")
	if err != nil {
		t.Fatal(err)
	}
	if !filepath.IsAbs(path) {
		t.Fatalf("not absolute: %s", path)
	}
}
