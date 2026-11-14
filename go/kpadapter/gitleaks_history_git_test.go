package kpadapter

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

// historyToken builds a generic-api-key fixture at runtime. The source must
// not contain the joined pattern: the repo's own gitleaks gate would fire.
func historyToken(suffix string) string {
	return "api_" + "key = \"" + "kp298proof" + suffix + "\""
}

func TestGitleaksAdapter_realGitLogSMatchesCommits(t *testing.T) {
	bin, err := filepath.Abs(filepath.Join("..", "..", "scripts", ".cache", "gitleaks"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(bin); err != nil {
		t.Skip("pinned gitleaks 8.30.1 is not in scripts/.cache")
	}
	tokenA := historyToken("key0123456789")
	tokenB := historyToken("key9876543210")
	tokenC := historyToken("key2468135790")
	repo := t.TempDir()
	git := func(args ...string) string {
		t.Helper()
		cmd := exec.Command("git", args...)
		cmd.Dir = repo
		cmd.Env = append(os.Environ(),
			"GIT_AUTHOR_NAME=kp-298",
			"GIT_AUTHOR_EMAIL=kp-298@example.com",
			"GIT_COMMITTER_NAME=kp-298",
			"GIT_COMMITTER_EMAIL=kp-298@example.com",
		)
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
		}
		return strings.TrimSpace(string(out))
	}
	git("init", "-q")
	if err := os.WriteFile(filepath.Join(repo, "leak.env"), []byte(tokenA+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "leak.env")
	git("commit", "-q", "-m", "add")
	shaA := git("rev-parse", "HEAD")
	if err := os.WriteFile(filepath.Join(repo, "leak.env"), []byte(tokenB+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "leak.env")
	git("commit", "-q", "-m", "replace")
	shaB := git("rev-parse", "HEAD")
	if err := os.WriteFile(filepath.Join(repo, "keep.env"), []byte(tokenC+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git("add", "keep.env")
	git("rm", "-q", "leak.env")
	git("commit", "-q", "-m", "drop")
	head := git("rev-parse", "HEAD")

	adapter := &GitleaksAdapter{HeadSHA: head}
	res, err := adapter.Run(context.Background(), repo, testGitleaksEntry(), bin)
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %q reason %q", res.Coverage, res.CoverageReason)
	}

	var leak, keep []kpreceipt.Finding
	for _, f := range res.Findings {
		switch f.Location.Path {
		case "leak.env":
			leak = append(leak, f)
		case "keep.env":
			keep = append(keep, f)
		default:
			t.Fatalf("unexpected path %s", f.Location.Path)
		}
	}
	if len(leak) != 2 {
		t.Fatalf("leak findings %d", len(leak))
	}
	if leak[0].Location.StartLine != 1 || leak[1].Location.StartLine != 1 {
		t.Fatalf("lines %d %d", leak[0].Location.StartLine, leak[1].Location.StartLine)
	}
	if leak[0].Commit == leak[1].Commit || leak[0].RuleID == leak[1].RuleID {
		t.Fatal("same file:line in two commits collapsed")
	}
	got := map[string]bool{leak[0].Commit: true, leak[1].Commit: true}
	if !got[shaA] || !got[shaB] {
		t.Fatalf("commits %v want %s and %s", got, shaA, shaB)
	}
	for _, f := range leak {
		if f.ExistsAtHead == nil || *f.ExistsAtHead {
			t.Fatal("removed leak.env must be absent at HEAD")
		}
	}
	if len(keep) != 1 || keep[0].Commit != head {
		t.Fatalf("keep findings %d", len(keep))
	}
	if keep[0].ExistsAtHead == nil || !*keep[0].ExistsAtHead {
		t.Fatal("keep.env must exist at HEAD")
	}

	logS := func(token string) map[string]bool {
		t.Helper()
		cmd := exec.Command("git", "log", "-S", token, "--format=%H")
		cmd.Dir = repo
		out, err := cmd.Output()
		if err != nil {
			t.Fatal(err)
		}
		set := map[string]bool{}
		for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
			if line != "" {
				set[line] = true
			}
		}
		return set
	}
	if !logS(tokenA)[shaA] || !logS(tokenB)[shaB] || !logS(tokenC)[head] {
		t.Fatal("finding commit is not in git log -S")
	}
}
