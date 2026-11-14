package kpcodesecurity

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestValidateRunSurfaceFlags_periodicRejectsBase(t *testing.T) {
	if err := validateRunSurfaceFlags(kpreceipt.SurfacePeriodic, "origin/main"); err == nil {
		t.Fatal("expected error")
	}
}

func TestRun_periodicSurfaceReceiptFields(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	res, err := Run(context.Background(), RunOptions{
		Root:    root,
		OutDir:  out,
		Surface: kpreceipt.SurfacePeriodic,
		Policy:  kppolicy.Default(),
		Deps:    stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Receipt.Scope != "full" {
		t.Fatalf("scope %q", res.Receipt.Scope)
	}
	if res.Receipt.BaseSHA != res.Receipt.HeadSHA {
		t.Fatalf("base %q head %q", res.Receipt.BaseSHA, res.Receipt.HeadSHA)
	}
	if res.Receipt.Surface != string(kpreceipt.SurfacePeriodic) {
		t.Fatalf("surface %q", res.Receipt.Surface)
	}
	if res.Receipt.SchemaVersion != "1.4" {
		t.Fatalf("schema %q", res.Receipt.SchemaVersion)
	}
}

func TestRun_defaultSurfaceUnchangedGolden(t *testing.T) {
	root := t.TempDir()
	out := t.TempDir()
	res, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if res.Receipt.Surface != "" {
		t.Fatalf("surface should be omitted, got %q", res.Receipt.Surface)
	}
}

func TestCLI_run_periodicWithBaseUsage(t *testing.T) {
	code := RunCLI([]string{"run", "--root", "/tmp", "--out", "/tmp/out", "--surface", "periodic", "--base", "main"}, nil, os.Stderr)
	if code != ExitUsage {
		t.Fatalf("code %d", code)
	}
}

func TestSnapshotFromGit_periodicNoBase(t *testing.T) {
	repo := filepath.Join(t.TempDir(), "repo")
	if err := os.MkdirAll(repo, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	initGitRepo(t, repo)
	snap, err := SnapshotFromGit(repo, "", testInstrDigest)
	if err != nil {
		t.Fatal(err)
	}
	if snap.Scope != "full" || snap.BaseSHA != snap.HeadSHA {
		t.Fatalf("snap scope=%q base=%q head=%q", snap.Scope, snap.BaseSHA, snap.HeadSHA)
	}
}

func initGitRepo(t *testing.T, repo string) {
	t.Helper()
	for _, args := range [][]string{
		{"init", "-q"},
		{"config", "user.email", "kp@test.invalid"},
		{"config", "user.name", "kp-test"},
		{"add", "main.go"},
		{"commit", "-q", "-m", "init"},
	} {
		if err := runGit(repo, args...); err != nil {
			t.Fatal(err)
		}
	}
}

func runGit(repo string, args ...string) error {
	gitArgs := append([]string{"-C", repo}, args...)
	return exec.Command("git", gitArgs...).Run()
}
