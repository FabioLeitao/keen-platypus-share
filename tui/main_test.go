package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestParseReviewCljTier0JSONMonitor(t *testing.T) {
	raw := []byte(`{"escalate_llm":false,"tier0_source":"remora","summary":"ok","report_markdown":"# tier-0"}`)
	escalate, source, summary, report, err := parseReviewCljTier0JSON(raw)
	if err != nil {
		t.Fatal(err)
	}
	if escalate {
		t.Fatal("expected monitor path escalate_llm false")
	}
	if source != "remora" || summary != "ok" || report != "# tier-0" {
		t.Fatalf("unexpected fields: %q %q %q", source, summary, report)
	}
}

func TestParseReviewCljTier0JSONInvalid(t *testing.T) {
	_, _, _, _, err := parseReviewCljTier0JSON([]byte("not-json"))
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestKpBinDirResolvesSiblingBinFromTuiBinary(t *testing.T) {
	root := t.TempDir()
	binDir := filepath.Join(root, "bin")
	tuiDir := filepath.Join(root, "tui")
	if err := os.MkdirAll(binDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(tuiDir, 0o755); err != nil {
		t.Fatal(err)
	}
	shim := filepath.Join(binDir, "kp-recon")
	if err := os.WriteFile(shim, []byte("#!/bin/sh\ntrue\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	fakeExe := filepath.Join(tuiDir, "kp-tui")
	if err := os.WriteFile(fakeExe, []byte{0}, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_BIN", "")
	prev := kpExecutable
	kpExecutable = func() (string, error) { return fakeExe, nil }
	defer func() { kpExecutable = prev }()
	got, err := kpBinDir()
	if err != nil {
		t.Fatal(err)
	}
	if got != filepath.Clean(binDir) {
		t.Fatalf("got %q want %q", got, binDir)
	}
}
