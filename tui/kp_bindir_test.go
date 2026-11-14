package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeShim(t *testing.T, binDir string, name string) {
	t.Helper()
	p := filepath.Join(binDir, name)
	if err := os.WriteFile(p, []byte("#!/bin/sh\ntrue\n"), 0o755); err != nil {
		t.Fatal(err)
	}
}

func withKpExecutable(t *testing.T, exe string) {
	t.Helper()
	prev := kpExecutable
	kpExecutable = func() (string, error) { return exe, nil }
	t.Cleanup(func() { kpExecutable = prev })
}

func TestKpBinDirKPBinAbsolute(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("KP_BIN", dir)
	got, err := kpBinDir()
	if err != nil {
		t.Fatal(err)
	}
	if got != filepath.Clean(dir) {
		t.Fatalf("got %q want %q", got, dir)
	}
	if !filepath.IsAbs(got) {
		t.Fatalf("expected absolute path, got %q", got)
	}
}

func TestKpBinDirKPBinRelativeErrors(t *testing.T) {
	t.Setenv("KP_BIN", "relative/bin")
	_, err := kpBinDir()
	if err == nil || !strings.Contains(err.Error(), "absolute") {
		t.Fatalf("expected relative KP_BIN error, got %v", err)
	}
}

func TestKpBinDirExeRelativeWhenShimsPresent(t *testing.T) {
	root := t.TempDir()
	binDir := filepath.Join(root, "bin")
	tuiDir := filepath.Join(root, "tui")
	if err := os.MkdirAll(binDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(tuiDir, 0o755); err != nil {
		t.Fatal(err)
	}
	writeShim(t, binDir, "kp-recon")
	fakeExe := filepath.Join(tuiDir, "kp-tui")
	if err := os.WriteFile(fakeExe, []byte{0}, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_BIN", "")
	withKpExecutable(t, fakeExe)
	got, err := kpBinDir()
	if err != nil {
		t.Fatal(err)
	}
	want := filepath.Clean(binDir)
	if got != want {
		t.Fatalf("got %q want %q", got, want)
	}
}

func TestKpBinDirIgnoresOperatorHomeLayout(t *testing.T) {
	root := t.TempDir()
	home := filepath.Join(root, "home")
	fakeLayout := filepath.Join(home, "Projects", "dev", "keen-platypus", "bin")
	if err := os.MkdirAll(fakeLayout, 0o755); err != nil {
		t.Fatal(err)
	}
	writeShim(t, fakeLayout, "kp-health")
	t.Setenv("HOME", home)
	t.Setenv("KP_BIN", "")
	withKpExecutable(t, filepath.Join(root, "nowhere", "kp-tui"))
	_, err := kpBinDir()
	if err == nil {
		t.Fatal("expected error when only operator layout exists")
	}
	if strings.Contains(err.Error(), `"bin"`) && !strings.Contains(err.Error(), "KP_BIN") {
		t.Fatalf("must not fall back to cwd bin, got %v", err)
	}
}

func TestKpBinDirHomeUnsetErrorsWithoutCwdBin(t *testing.T) {
	t.Setenv("KP_BIN", "")
	t.Setenv("HOME", "")
	withKpExecutable(t, filepath.Join(t.TempDir(), "orphan", "kp-tui"))
	got, err := kpBinDir()
	if err == nil {
		t.Fatal("expected error")
	}
	if got == "bin" {
		t.Fatal("must never return relative \"bin\"")
	}
}

func TestKpBinDirSuccessfulPathsAreAbsolute(t *testing.T) {
	cases := []struct {
		name string
		run  func(t *testing.T) (string, error)
	}{
		{
			name: "kp_bin",
			run: func(t *testing.T) (string, error) {
				t.Setenv("KP_BIN", t.TempDir())
				return kpBinDir()
			},
		},
		{
			name: "exe_relative",
			run: func(t *testing.T) (string, error) {
				root := t.TempDir()
				binDir := filepath.Join(root, "bin")
				tuiDir := filepath.Join(root, "tui")
				_ = os.MkdirAll(binDir, 0o755)
				_ = os.MkdirAll(tuiDir, 0o755)
				writeShim(t, binDir, "kp-code-review")
				fakeExe := filepath.Join(tuiDir, "kp-tui")
				_ = os.WriteFile(fakeExe, []byte{0}, 0o755)
				t.Setenv("KP_BIN", "")
				withKpExecutable(t, fakeExe)
				return kpBinDir()
			},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := tc.run(t)
			if err != nil {
				t.Fatal(err)
			}
			if !filepath.IsAbs(got) {
				t.Fatalf("expected absolute path, got %q", got)
			}
		})
	}
}

func TestResolveKpToolReturnsKpBinDirError(t *testing.T) {
	t.Setenv("KP_BIN", "")
	withKpExecutable(t, filepath.Join(t.TempDir(), "missing", "kp-tui"))
	_, err := resolveKpTool("kp-recon", "example.com")
	if err == nil {
		t.Fatal("expected kpBinDir resolution error")
	}
	if !strings.Contains(err.Error(), "KP_BIN") {
		t.Fatalf("error should mention KP_BIN, got %v", err)
	}
}
