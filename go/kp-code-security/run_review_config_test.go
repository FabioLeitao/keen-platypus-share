package kpcodesecurity

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
)

func TestRun_reviewConfigErrorAborts(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "a.py"), []byte("x = 1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	out := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:    root,
		OutDir:  out,
		BaseRef: "topicbase",
		Policy:  kppolicy.Default(),
		Deps: RunDeps{
			Inventory: func(string) (kpinventory.Document, error) {
				return kpinventory.Document{
					SchemaVersion:     "1",
					DigestTreeSignals: strings.Repeat("a", 64),
				}, nil
			},
			Plan: func(kpinventory.Document) []kpinventory.ToolPlanEntry { return nil },
			Snapshot: func(_, _, digest string) (kpadapter.Snapshot, error) {
				if digest == "" {
					digest = testInstrDigest
				}
				return kpadapter.Snapshot{
					Repo:               "local",
					Mission:            kpinventory.MissionCodeSecurity,
					BaseSHA:            "not-hex",
					HeadSHA:            testHeadSHA,
					Scope:              "diff",
					InstructionsDigest: digest,
				}, nil
			},
		},
	})
	if err == nil {
		t.Fatal("a base that is not a hex commit must abort the run")
	}
	if !strings.Contains(err.Error(), "hex commit") {
		t.Fatalf("error %v", err)
	}
	if _, statErr := os.Stat(filepath.Join(out, receiptFileName)); !os.IsNotExist(statErr) {
		t.Fatalf("receipt after abort: %v", statErr)
	}
}

func TestArmTrustedReview_wiresBaseConfig(t *testing.T) {
	repo := t.TempDir()
	gitReview(t, repo, "init")
	gitReview(t, repo, "config", "user.email", "kp-test@example.com")
	gitReview(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "a.sh"), []byte("#!/bin/sh\necho $1\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".shellcheckrc"), []byte("disable=SC2086\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	gitReview(t, repo, "add", "a.sh", ".shellcheckrc")
	gitReview(t, repo, "commit", "-m", "base")
	base := strings.TrimSpace(gitReviewOut(t, repo, "rev-parse", "HEAD"))
	gitReview(t, repo, "branch", "topicbase")
	if err := os.WriteFile(filepath.Join(repo, ".shellcheckrc"), []byte("enable=all\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".bandit"), []byte("[bandit]\nskips = B105\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, "osv-scanner.toml"), []byte("[[IgnoredVulns]]\nid = \"GHSA-29mw-wpgm-hmr9\"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repo, ".grype.yaml"), []byte("ignore:\n  - vulnerability: GHSA-29mw-wpgm-hmr9\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	gitReview(t, repo, "add", ".shellcheckrc", ".bandit", "osv-scanner.toml", ".grype.yaml")
	gitReview(t, repo, "commit", "-m", "head silences")

	var opts kpadapter.BuiltinAdapterOptions
	if _, err := armTrustedReview(repo, "topicbase", &opts); err == nil {
		t.Fatal("symbolic ref must be refused")
	}
	snap, err := SnapshotFromGit(repo, "topicbase", "digest")
	if err != nil {
		t.Fatal(err)
	}
	if snap.BaseSHA != base {
		t.Fatalf("resolved %s want %s", snap.BaseSHA, base)
	}
	cleanup, err := armTrustedReview(repo, snap.BaseSHA, &opts)
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup()
	if !opts.RuffIsolate {
		t.Fatal("ruff isolate was not armed")
	}
	if opts.TrustedRuffConfig != "" {
		t.Fatalf("base has no ruff config, got %s", opts.TrustedRuffConfig)
	}
	if opts.BanditIni == "" {
		t.Fatal("bandit ini was not armed")
	}
	ini, err := os.ReadFile(opts.BanditIni)
	if err != nil {
		t.Fatal(err)
	}
	if strings.TrimSpace(string(ini)) != "[bandit]" {
		t.Fatalf("empty base ini: %q", ini)
	}
	if !opts.ShellcheckNorc && opts.ShellcheckRC == "" {
		t.Fatal("shellcheck was not armed")
	}
	if opts.ShellcheckNorc {
		t.Fatal("base .shellcheckrc should be --rcfile, not --norc")
	}
	rc, err := os.ReadFile(opts.ShellcheckRC)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(rc), "disable=SC2086") {
		t.Fatalf("rc is not the base file: %q", rc)
	}
	if strings.Contains(string(rc), "enable=all") {
		t.Fatal("rc copied the working tree")
	}
	if opts.OSVConfig == "" || opts.GrypeConfig == "" {
		t.Fatal("supply config was not armed")
	}
	osvBody, err := os.ReadFile(opts.OSVConfig)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(osvBody), "GHSA-29mw-wpgm-hmr9") {
		t.Fatalf("osv config copied the working tree: %q", osvBody)
	}
	grypeBody, err := os.ReadFile(opts.GrypeConfig)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(grypeBody), "GHSA-29mw-wpgm-hmr9") {
		t.Fatalf("grype config copied the working tree: %q", grypeBody)
	}
	if !opts.ZizmorNoConfig || opts.ZizmorConfig != "" {
		t.Fatalf("base has no zizmor.yml: noConfig=%v path=%s", opts.ZizmorNoConfig, opts.ZizmorConfig)
	}
	if !opts.TrivyIsolate || opts.TrivyConfig != "" || opts.TrivyIgnore != "" {
		t.Fatalf("base has no trivy file: isolate=%v config=%q ignore=%q", opts.TrivyIsolate, opts.TrivyConfig, opts.TrivyIgnore)
	}
	if !opts.HadolintNoPragma || opts.HadolintConfig == "" {
		t.Fatalf("hadolint was not armed: pragma=%v config=%q", opts.HadolintNoPragma, opts.HadolintConfig)
	}
	hadolintBody, err := os.ReadFile(opts.HadolintConfig)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(hadolintBody), "ignored:") {
		t.Fatalf("neutral hadolint config: %q", hadolintBody)
	}
	if !opts.KicsExcludeGitignore || opts.KicsConfig != "" {
		t.Fatalf("base has no kics config: exclude=%v config=%q", opts.KicsExcludeGitignore, opts.KicsConfig)
	}
}

func gitReview(t *testing.T, dir string, args ...string) {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
	}
}

func gitReviewOut(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	out, err := cmd.Output()
	if err != nil {
		t.Fatalf("git %s: %v", strings.Join(args, " "), err)
	}
	return string(out)
}
