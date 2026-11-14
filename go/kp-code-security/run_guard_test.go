package kpcodesecurity

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_baseRefRecordsConfigGuard(t *testing.T) {
	root := t.TempDir()
	git := func(args ...string) {
		t.Helper()
		cmd := exec.Command("git", args...)
		cmd.Dir = root
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=kp", "GIT_AUTHOR_EMAIL=kp@example",
			"GIT_COMMITTER_NAME=kp", "GIT_COMMITTER_EMAIL=kp@example",
		)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v %s", args, err, out)
		}
	}
	git("init")
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "main.go")
	git("commit", "-m", "base")
	base := strings.TrimSpace(gitOut(t, root, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n// #nosec\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "main.go")
	git("commit", "-m", "marker")
	res, err := Run(context.Background(), RunOptions{
		Root:    root,
		OutDir:  t.TempDir(),
		BaseRef: base,
		Policy:  kppolicy.Default(),
		Deps:    stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	var tool *kpreceipt.ToolRecord
	for i := range res.Receipt.Tools {
		if res.Receipt.Tools[i].Name == kpconfigguard.ToolName {
			tool = &res.Receipt.Tools[i]
		}
	}
	if tool == nil {
		t.Fatal("config guard did not run")
	}
	if !strings.Contains(tool.CoverageReason, "lines=") {
		t.Fatalf("counts missing: %q", tool.CoverageReason)
	}
	found := false
	for _, f := range res.Receipt.Findings {
		if f.Tool == kpconfigguard.ToolName && strings.Contains(f.RuleID, "suppression") {
			found = true
		}
	}
	if !found {
		t.Fatal("added marker was not reported")
	}
}

func gitOut(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	out, err := cmd.Output()
	if err != nil {
		t.Fatal(err)
	}
	return string(out)
}
