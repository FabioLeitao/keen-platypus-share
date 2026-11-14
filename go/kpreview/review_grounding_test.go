package kpreview

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func TestParseGitHubRepoFromRemote(t *testing.T) {
	cases := []struct {
		in   string
		want string
		ok   bool
	}{
		{"git@github.com:DataBoar/keen-platypus.git", "databoar/keen-platypus", true},
		{"https://github.com/DataBoar/data-boar", "databoar/data-boar", true},
		{"ssh://git@github.com/owner/repo.git", "owner/repo", true},
		{"ssh://git@ssh.github.com:443/DataBoar/data-boar.git", "databoar/data-boar", true},
		{"not-a-url", "", false},
	}
	for _, c := range cases {
		got, ok := ParseGitHubRepoFromRemote(c.in)
		if ok != c.ok || got != c.want {
			t.Fatalf("%q -> %q %v want %q %v", c.in, got, ok, c.want, c.ok)
		}
	}
}

func TestValidatePRReviewGroundingRepoMismatch(t *testing.T) {
	dir := initTestGitRepo(t, "https://github.com/DataBoar/keen-platypus.git", "README.md")
	t.Setenv("KP_REVIEW_ROOT", dir)
	err := ValidatePRReviewGrounding(dir, "DataBoar/data-boar", "1", []ChangedFile{{Filename: "README.md"}})
	ge, ok := err.(*GroundingError)
	if !ok || ge.Code != GroundingCodeRepoMismatch {
		t.Fatalf("got %v", err)
	}
}

func TestValidatePRReviewGroundingCheckoutMissing(t *testing.T) {
	dir := initTestGitRepo(t, "https://github.com/DataBoar/data-boar.git", "README.md")
	err := ValidatePRReviewGrounding(dir, "DataBoar/data-boar", "1", []ChangedFile{{Status: "modified", Filename: "missing.go"}})
	ge, ok := err.(*GroundingError)
	if !ok || ge.Code != GroundingCodeCheckoutMissing {
		t.Fatalf("got %v", err)
	}
}

func TestParseChangedFilesStatusAndFilename(t *testing.T) {
	got := ParseChangedFiles("modified\tREADME.md\nremoved\tgone.go\nlegacy.go\n\n")
	if len(got) != 3 {
		t.Fatalf("len=%d", len(got))
	}
	if got[0].Status != "modified" || got[0].Filename != "README.md" {
		t.Fatalf("%+v", got[0])
	}
	if !ChangedFileRemoved(got[1]) || got[1].Filename != "gone.go" {
		t.Fatalf("%+v", got[1])
	}
	if got[2].Status != "" || got[2].Filename != "legacy.go" {
		t.Fatalf("%+v", got[2])
	}
	if !ChangedFileRemoved(ChangedFile{Status: "REMOVED", Filename: "x"}) {
		t.Fatal("status compare must be case-insensitive")
	}
}

func TestValidateIssueReviewGroundingScanPaths(t *testing.T) {
	dir := initTestGitRepo(t, "https://github.com/DataBoar/data-boar.git", "README.md")
	t.Setenv("KP_REVIEW_ROOT", dir)
	if err := os.Mkdir(filepath.Join(dir, "pkg"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := ValidateIssueReviewGrounding(dir, "DataBoar/data-boar", []string{"pkg"}); err != nil {
		t.Fatalf("existing directory: %v", err)
	}
	if err := ValidateIssueReviewGrounding(dir, "DataBoar/data-boar", []string{"README.md"}); err != nil {
		t.Fatalf("regular file: %v", err)
	}
	err := ValidateIssueReviewGrounding(dir, "DataBoar/data-boar", []string{"missing.go"})
	ge, ok := err.(*GroundingError)
	if !ok || ge.Code != GroundingCodeCheckoutMissing {
		t.Fatalf("missing path: %v", err)
	}
}

func TestValidatePRReviewGroundingSkipsRemoved(t *testing.T) {
	dir := initTestGitRepo(t, "https://github.com/DataBoar/data-boar.git", "README.md")
	t.Setenv("KP_REVIEW_ROOT", dir)
	stub, err := filepath.Abs(filepath.Join("..", "..", "tests", "fixtures", "bin-stubs"))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", stub+string(os.PathListSeparator)+os.Getenv("PATH"))
	err = ValidatePRReviewGrounding(dir, "DataBoar/data-boar", "1", []ChangedFile{
		{Status: "removed", Filename: "gone.go"},
		{Status: "modified", Filename: "README.md"},
	})
	if err != nil {
		t.Fatal(err)
	}
}

func initTestGitRepo(t *testing.T, originURL, trackedFile string) string {
	t.Helper()
	dir := t.TempDir()
	runGit(t, dir, "init")
	runGit(t, dir, "config", "user.email", "t@test.local")
	runGit(t, dir, "config", "user.name", "t")
	if err := os.WriteFile(filepath.Join(dir, trackedFile), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGit(t, dir, "add", trackedFile)
	runGit(t, dir, "commit", "-m", "init")
	runGit(t, dir, "remote", "add", "origin", originURL)
	head := runGitOut(t, dir, "rev-parse", "HEAD")
	t.Setenv("KP_GH_STUB_HEAD_REF", head)
	return dir
}

func runGit(t *testing.T, dir string, args ...string) {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("git %v: %v %s", args, err, out)
	}
}

func runGitOut(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	out, err := cmd.Output()
	if err != nil {
		t.Fatal(err)
	}
	return string(out)
}
