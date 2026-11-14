package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func gitRepo(t *testing.T, files map[string]string) string {
	t.Helper()
	dir := t.TempDir()
	for rel, body := range files {
		p := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	for _, args := range [][]string{
		{"init"}, {"config", "user.email", "t@test.local"}, {"config", "user.name", "t"},
		{"add", "-A"}, {"commit", "-m", "init"},
		{"remote", "add", "origin", "https://github.com/DataBoar/example.git"},
	} {
		if out, err := exec.Command("git", append([]string{"-C", dir}, args...)...).CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v %s", args, err, out)
		}
	}
	return dir
}

func runPrep(t *testing.T, args []string, body string) output {
	t.Helper()
	t.Setenv("KP_REVIEW_ROOT", "")
	var out, errb bytes.Buffer
	if code := run(args, strings.NewReader(body), &out, &errb); code != 0 {
		t.Fatalf("exit %d: %s", code, errb.String())
	}
	var o output
	if err := json.Unmarshal(out.Bytes(), &o); err != nil {
		t.Fatalf("not json: %q", out.String())
	}
	return o
}

func TestSharedPrefixListAndConfinement(t *testing.T) {
	root := gitRepo(t, map[string]string{
		"handlers/Handle-a.ps1": "a", "handlers/Handle-b.ps1": "b", "src/x.go": "x",
	})
	body := "All handlers (`handlers/Handle-a.ps1`, `Handle-b.ps1`) leak; see also `../../etc/passwd`, `/etc/passwd` and `src/x.go`."
	o := runPrep(t, []string{"--root", root, "--repo", "DataBoar/example"}, body)
	if !o.OK {
		t.Fatalf("grounding should pass: %+v", o)
	}
	want := map[string]bool{"handlers/Handle-a.ps1": true, "handlers/Handle-b.ps1": true, "src/x.go": true}
	if len(o.ScanPaths) != 3 {
		t.Fatalf("scan paths: %v", o.ScanPaths)
	}
	for _, p := range o.ScanPaths {
		if !want[p] {
			t.Fatalf("unexpected scan path %q in %v", p, o.ScanPaths)
		}
	}
	joined := strings.Join(o.Rejected, ",")
	if !strings.Contains(joined, "../../etc/passwd") {
		t.Fatalf("traversal must be reported as rejected: %v", o.Rejected)
	}
	for _, p := range o.ScanPaths {
		if strings.Contains(p, "..") || strings.HasPrefix(p, "/") {
			t.Fatalf("a path outside the checkout was kept: %q", p)
		}
	}
	if o.Grounding != "full" || o.TargetPath == "" {
		t.Fatalf("%+v", o)
	}
}

func TestMissingCitedPathFailsGroundingClosed(t *testing.T) {
	root := gitRepo(t, map[string]string{"src/x.go": "x"})
	o := runPrep(t, []string{"--root", root, "--repo", "DataBoar/example"}, "see `src/gone.go`")
	if o.OK || o.ErrorCode != "checkout_missing" || !strings.Contains(o.ErrorDetail, "src/gone.go") {
		t.Fatalf("%+v", o)
	}
}

func TestRepoMismatchFailsGroundingClosed(t *testing.T) {
	root := gitRepo(t, map[string]string{"src/x.go": "x"})
	o := runPrep(t, []string{"--root", root, "--repo", "Other/thing"}, "see `src/x.go`")
	if o.OK || o.ErrorCode != "repo_mismatch" {
		t.Fatalf("%+v", o)
	}
}

func TestDiffOnlySkipsGrounding(t *testing.T) {
	root := gitRepo(t, map[string]string{"src/x.go": "x"})
	o := runPrep(t, []string{"--root", root, "--repo", "Other/thing", "--diff-only"}, "see `src/gone.go`")
	if !o.OK || o.Grounding != "diff_only" {
		t.Fatalf("%+v", o)
	}
}

func TestScanPathOverridesTheBody(t *testing.T) {
	root := gitRepo(t, map[string]string{"src/x.go": "x", "src/y.go": "y"})
	o := runPrep(t, []string{"--root", root, "--repo", "DataBoar/example", "--scan-path", "src/y.go"}, "see `src/x.go`")
	if !o.OK || len(o.ScanPaths) != 1 || o.ScanPaths[0] != "src/y.go" {
		t.Fatalf("%+v", o)
	}
}

func TestNoPathsIsFine(t *testing.T) {
	root := gitRepo(t, map[string]string{"src/x.go": "x"})
	o := runPrep(t, []string{"--root", root, "--repo", "DataBoar/example"}, "the server is at `10.0.0.1` and 1.2.3 is the version")
	if !o.OK || len(o.ScanPaths) != 0 || o.TargetPath != "" {
		t.Fatalf("bare IPs and versions must not count as paths: %+v", o)
	}
}

func TestUsageErrors(t *testing.T) {
	var out, errb bytes.Buffer
	if code := run([]string{"--repo", "a/b"}, strings.NewReader(""), &out, &errb); code != 2 {
		t.Fatalf("missing --root should be usage exit 2, got %d", code)
	}
	if code := run([]string{"--nope"}, strings.NewReader(""), &out, &errb); code != 2 {
		t.Fatalf("unknown option should be usage exit 2, got %d", code)
	}
}
