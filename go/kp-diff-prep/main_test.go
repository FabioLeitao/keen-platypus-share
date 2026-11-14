package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func gitRepoTwoCommits(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	for _, args := range [][]string{
		{"init"}, {"config", "user.email", "t@test.local"}, {"config", "user.name", "t"},
	} {
		if out, err := exec.Command("git", append([]string{"-C", dir}, args...)...).CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v %s", args, err, out)
		}
	}
	if err := os.WriteFile(filepath.Join(dir, "a.txt"), []byte("a"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, dir, "add", "a.txt")
	runGit(t, dir, "commit", "-m", "a")
	if err := os.WriteFile(filepath.Join(dir, "b.txt"), []byte("b"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, dir, "add", "b.txt")
	runGit(t, dir, "commit", "-m", "b")
	runGit(t, dir, "remote", "add", "origin", "https://github.com/DataBoar/example.git")
	return dir
}

func runGit(t *testing.T, dir string, args ...string) {
	t.Helper()
	if out, err := exec.Command("git", append([]string{"-C", dir}, args...)...).CombinedOutput(); err != nil {
		t.Fatalf("git %v: %v %s", args, err, out)
	}
}

func runDiffPrep(t *testing.T, args []string) output {
	t.Helper()
	t.Setenv("KP_REVIEW_ROOT", "")
	var out, errb bytes.Buffer
	if code := run(args, &out, &errb); code != 0 {
		t.Fatalf("exit %d: %s", code, errb.String())
	}
	var o output
	if err := json.Unmarshal(out.Bytes(), &o); err != nil {
		t.Fatalf("not json: %q", out.String())
	}
	return o
}

func TestDiffPrepHappyPath(t *testing.T) {
	root := gitRepoTwoCommits(t)
	o := runDiffPrep(t, []string{"--root", root, "--base", "HEAD~1", "--repo", "DataBoar/example"})
	if !o.OK || o.BaseSHA == "" || o.HeadSHA == "" {
		t.Fatalf("%+v", o)
	}
	if len(o.ScanPaths) != 1 || o.ScanPaths[0] != "b.txt" {
		t.Fatalf("%v", o.ScanPaths)
	}
}
