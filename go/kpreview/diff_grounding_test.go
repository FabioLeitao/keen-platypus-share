package kpreview

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestGitDiffNameStatusThreeDot(t *testing.T) {
	dir := initTwoCommitRepo(t)
	base := "HEAD~1"
	files, err := GitDiffNameStatus(dir, base)
	if err != nil {
		t.Fatal(err)
	}
	if len(files) != 1 || files[0].Filename != "b.txt" {
		t.Fatalf("got %+v", files)
	}
}

func TestPrepareBaseDiffClean(t *testing.T) {
	dir := initTwoCommitRepo(t)
	out := PrepareBaseDiff(dir, "HEAD~1", "DataBoar/example", false)
	if !out.OK {
		t.Fatalf("%+v", out)
	}
	if out.BaseSHA == "" || out.HeadSHA == "" || out.BaseSHA == out.HeadSHA {
		t.Fatalf("shas: base=%q head=%q", out.BaseSHA, out.HeadSHA)
	}
	if out.RepoIdentity != "databoar/example" {
		t.Fatalf("identity %q", out.RepoIdentity)
	}
	if len(out.ScanPaths) != 1 || out.ScanPaths[0] != "b.txt" {
		t.Fatalf("scan %v", out.ScanPaths)
	}
}

func TestPrepareBaseDiffLocalIdentityWithoutGitHubOrigin(t *testing.T) {
	dir := initTwoCommitRepoBareRemote(t)
	out := PrepareBaseDiff(dir, "HEAD~1", "", false)
	if !out.OK {
		t.Fatalf("%+v", out)
	}
	if !strings.HasPrefix(out.RepoIdentity, "local:") {
		t.Fatalf("identity %q", out.RepoIdentity)
	}
}

func TestPrepareBaseDiffBaseRefNotFound(t *testing.T) {
	dir := initTwoCommitRepo(t)
	out := PrepareBaseDiff(dir, "no-such-ref", "DataBoar/example", false)
	if out.OK || out.ErrorCode != GroundingCodeBaseRefInvalid {
		t.Fatalf("%+v", out)
	}
}

func TestPrepareBaseDiffRootReadmeAmongFourIsNotAmbiguous(t *testing.T) {
	dir := initFourReadmeRepo(t)
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("root changed\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "lab", "preflight", "sweep.txt"), []byte("sweep\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, dir, "add", "README.md", "lab/preflight/sweep.txt")
	runGit(t, dir, "commit", "-m", "touch root readme and a unique file")
	out := PrepareBaseDiff(dir, "HEAD~1", "DataBoar/example", false)
	if !out.OK || out.ErrorCode != "" {
		t.Fatalf("%+v", out)
	}
	if out.Grounding != GroundingFull {
		t.Fatalf("grounding %q", out.Grounding)
	}
	got := strings.Join(out.ScanPaths, "\n")
	if !strings.Contains(got, "README.md") || !strings.Contains(got, "lab/preflight/sweep.txt") {
		t.Fatalf("scan %v", out.ScanPaths)
	}
	for _, p := range out.ScanPaths {
		if p == ".cursor/README.md" || p == "docs/adr/README.md" || p == "lab/preflight/README.md" {
			t.Fatalf("unchanged readme included: %v", out.ScanPaths)
		}
	}
}

func TestFilterAmbiguousBareNameKeepsExactRootAndOtherFiles(t *testing.T) {
	dir := initFourReadmeRepo(t)
	for _, rel := range []string{"a/foo.txt", "b/foo.txt"} {
		p := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	runGit(t, dir, "add", "-A")
	runGit(t, dir, "commit", "-m", "two foo")
	keep, isolated, err := filterAmbiguousChangedFiles(dir, []ChangedFile{
		{Status: "modified", Filename: "README.md"},
		{Status: "modified", Filename: "lab/preflight/sweep.txt"},
		{Status: "modified", Filename: "foo.txt"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(isolated) != 1 || isolated[0].Filename != "foo.txt" {
		t.Fatalf("isolated %+v", isolated)
	}
	if len(keep) != 2 || keep[0].Filename != "README.md" || keep[1].Filename != "lab/preflight/sweep.txt" {
		t.Fatalf("keep %+v", keep)
	}
}

func TestGroundChangedFilesKeepsUniqueAndNamesIsolated(t *testing.T) {
	dir := t.TempDir()
	runGit(t, dir, "init")
	runGit(t, dir, "config", "user.email", "t@test.local")
	runGit(t, dir, "config", "user.name", "t")
	for _, rel := range []string{"notes.txt", "a/foo.txt", "b/foo.txt"} {
		p := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(rel+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	runGit(t, dir, "add", "-A")
	runGit(t, dir, "commit", "-m", "unique plus two foo")
	runGit(t, dir, "remote", "add", "origin", "https://github.com/DataBoar/example.git")
	out := groundChangedFiles(dir, []ChangedFile{
		{Status: "modified", Filename: "notes.txt"},
		{Status: "modified", Filename: "foo.txt"},
	}, false)
	if !out.OK || out.ErrorCode != "" {
		t.Fatalf("%+v", out)
	}
	if len(out.ChangedFiles) != 1 || out.ChangedFiles[0].Filename != "notes.txt" {
		t.Fatalf("changed %+v", out.ChangedFiles)
	}
	if len(out.ScanPaths) != 1 || out.ScanPaths[0] != "notes.txt" {
		t.Fatalf("scan %v", out.ScanPaths)
	}
	if len(out.IsolatedFiles) != 1 {
		t.Fatalf("isolated %+v", out.IsolatedFiles)
	}
	if out.IsolatedFiles[0].Path != "foo.txt" || out.IsolatedFiles[0].Reason != "caminho ambíguo: 2 rastreados" {
		t.Fatalf("isolated %+v", out.IsolatedFiles[0])
	}
}

func TestPrepareBaseDiffAmbiguousBareBasenameFailsClosed(t *testing.T) {
	dir := t.TempDir()
	runGit(t, dir, "init")
	runGit(t, dir, "config", "user.email", "t@test.local")
	runGit(t, dir, "config", "user.name", "t")
	for _, rel := range []string{"a/foo.txt", "b/foo.txt"} {
		p := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	runGit(t, dir, "add", "-A")
	runGit(t, dir, "commit", "-m", "init")
	runGit(t, dir, "remote", "add", "origin", "https://github.com/DataBoar/example.git")
	// Crafted changed list: bare basename when two tracked paths share it (#233 stricter than #220).
	err := validateAmbiguousBareBasenames(dir, []ChangedFile{{Status: "modified", Filename: "foo.txt"}})
	ge, ok := err.(*GroundingError)
	if !ok || ge.Code != GroundingCodeAmbiguousPath {
		t.Fatalf("got %v", err)
	}
}

func initFourReadmeRepo(t *testing.T) string {
	dir := t.TempDir()
	runGit(t, dir, "init")
	runGit(t, dir, "config", "user.email", "t@test.local")
	runGit(t, dir, "config", "user.name", "t")
	for _, rel := range []string{
		"README.md",
		".cursor/README.md",
		"docs/adr/README.md",
		"lab/preflight/README.md",
	} {
		p := filepath.Join(dir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(rel+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	runGit(t, dir, "add", "-A")
	runGit(t, dir, "commit", "-m", "four readmes")
	runGit(t, dir, "remote", "add", "origin", "https://github.com/DataBoar/example.git")
	return dir
}

func initTwoCommitRepo(t *testing.T) string {
	dir := t.TempDir()
	runGit(t, dir, "init")
	runGit(t, dir, "config", "user.email", "t@test.local")
	runGit(t, dir, "config", "user.name", "t")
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

func initTwoCommitRepoBareRemote(t *testing.T) string {
	dir := initTwoCommitRepo(t)
	runGit(t, dir, "remote", "set-url", "origin", "file:///tmp/not-github.git")
	return dir
}
