package main

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestResolveKpToolCodeReviewInsertsPOSIXSep(t *testing.T) {
	t.Setenv("KP_BIN", t.TempDir())
	cmd, err := resolveKpTool("kp-code-review", "tui/main.go")
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(cmd.Path) != "kp-code-review" {
		t.Fatalf("path %q", cmd.Path)
	}
	if len(cmd.Args) != 3 || cmd.Args[1] != "--" || cmd.Args[2] != "tui/main.go" {
		t.Fatalf("args %#v", cmd.Args)
	}
}

func TestResolveKpToolReconOmitsSep(t *testing.T) {
	t.Setenv("KP_BIN", t.TempDir())
	cmd, err := resolveKpTool("kp-recon", "-oN")
	if err != nil {
		t.Fatal(err)
	}
	if len(cmd.Args) != 2 || cmd.Args[1] != "-oN" {
		t.Fatalf("args %#v", cmd.Args)
	}
}

func TestResolveKpToolRejectsUnknownAndTraversal(t *testing.T) {
	if _, err := resolveKpTool("kp-not-a-tool"); err == nil {
		t.Fatal("expected unknown tool error")
	}
	if _, err := resolveKpTool("../kp-recon"); err == nil {
		t.Fatal("expected basename error")
	}
}

func TestResolveKpToolZeroStaysExternal(t *testing.T) {
	t.Setenv("KP_ZERO_ACP_BIN", "")
	cmd, err := resolveKpTool("zero", "acp")
	if err != nil {
		t.Fatal(err)
	}
	if filepath.Base(cmd.Path) != "zero" {
		t.Fatalf("path %q", cmd.Path)
	}
	binDir, err := kpBinDir()
	if err == nil && strings.HasPrefix(cmd.Path, binDir+string(filepath.Separator)) {
		t.Fatalf("zero resolved under kp bin: %q", cmd.Path)
	}
	if len(cmd.Args) != 2 || cmd.Args[1] != "acp" {
		t.Fatalf("args %#v", cmd.Args)
	}
}
