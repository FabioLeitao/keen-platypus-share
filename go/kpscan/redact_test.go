package kpscan

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

// fakeInstall monta uma raiz com go/kp-redact/go.mod e um kp-redact falso em cada pasta de dirs.
func fakeInstall(t *testing.T, dirs ...string) string {
	t.Helper()
	root := t.TempDir()
	writeExec(t, filepath.Join(root, "go", "kp-redact", "go.mod"))
	for _, d := range dirs {
		writeExec(t, filepath.Join(root, d, "kp-redact"))
	}
	return root
}

func writeExec(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("#!/bin/sh\ncat\n"), 0o755); err != nil { //#nosec G306 -- fake executable in a test dir
		t.Fatal(err)
	}
}

func skipOnWindows(t *testing.T) {
	t.Helper()
	if runtime.GOOS == "windows" {
		t.Skip("fakes are shell scripts without .exe")
	}
}

// #457: argv0 sem barra e fora do PATH não identifica instalação; o cwd nunca serve de raiz.
func TestBareArgv0NeverResolvesFromCwd(t *testing.T) {
	hostile := fakeInstall(t, ".", "bin")
	writeExec(t, filepath.Join(hostile, "kp-vuln-scan"))
	t.Chdir(hostile)
	for _, path := range []string{t.TempDir(), "", ".", "bin"} {
		t.Setenv("PATH", path)
		for _, argv0 := range []string{"kp-vuln-scan", ""} {
			if got := RepoRoot(argv0); got != "" {
				t.Errorf("PATH=%q RepoRoot(%q) = %q, want empty", path, argv0, got)
			}
			if got, err := ResolveRedactBin("kp-vuln-scan", argv0); err == nil {
				t.Errorf("PATH=%q ResolveRedactBin(%q) = %q, want error", path, argv0, got)
			}
		}
	}
}

// Binário chamado pelo nome e achado pelo PATH: vale a pasta em que o PATH o achou.
func TestBareArgv0ResolvesFromPathInstall(t *testing.T) {
	skipOnWindows(t)
	root := fakeInstall(t, "bin")
	writeExec(t, filepath.Join(root, "go", "kp-vuln-scan", "kp-vuln-scan"))
	t.Chdir(fakeInstall(t, ".", "bin"))
	t.Setenv("PATH", filepath.Join(root, "go", "kp-vuln-scan"))
	if got := RepoRoot("kp-vuln-scan"); got != root {
		t.Errorf("RepoRoot = %q, want %q", got, root)
	}
	want := filepath.Join(root, "bin", "kp-redact")
	if got, err := ResolveRedactBin("kp-vuln-scan", "kp-vuln-scan"); err != nil || got != want {
		t.Errorf("ResolveRedactBin = %q, %v; want %q", got, err, want)
	}
}

func TestArgv0WithPathKeepsSiblingAndRoot(t *testing.T) {
	root := fakeInstall(t, "bin", "app")
	t.Setenv("PATH", t.TempDir())
	t.Chdir(root)
	want := filepath.Join(root, "app", "kp-redact")
	for _, argv0 := range []string{filepath.Join(root, "app", "kp-vuln-scan"), "./app/kp-vuln-scan"} {
		if got := RepoRoot(argv0); got != root {
			t.Errorf("RepoRoot(%q) = %q, want %q", argv0, got, root)
		}
		if got, err := ResolveRedactBin("kp-vuln-scan", argv0); err != nil || got != want {
			t.Errorf("ResolveRedactBin(%q) = %q, %v; want %q", argv0, got, err, want)
		}
	}
}

func TestResolveRedactBinPrefersPath(t *testing.T) {
	skipOnWindows(t)
	dir := t.TempDir()
	want := filepath.Join(dir, "kp-redact")
	writeExec(t, want)
	t.Setenv("PATH", dir)
	if got, err := ResolveRedactBin("kp-vuln-scan", "kp-vuln-scan"); err != nil || got != want {
		t.Errorf("ResolveRedactBin = %q, %v; want %q", got, err, want)
	}
}
