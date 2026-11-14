package kpbaseline

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestClassify_trustedRefIgnoresHeadSuppressions(t *testing.T) {
	repo := initGitRepo(t)
	baseSHA := gitRevParse(t, repo, "HEAD")

	finding := kpreceipt.Finding{
		RuleID:         "go.lang.security.unsafe",
		Tool:           "semgrep",
		ToolSeverity:   "ERROR",
		CandidateState: kpreceipt.CandidateConfirmed,
		Location: kpreceipt.Location{
			Path:        "pkg/x.go",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: strings.Repeat("a", 40),
		},
	}
	fp, err := FingerprintFinding(finding)
	if err != nil {
		t.Fatal(err)
	}
	secDir := filepath.Join(repo, ".kp", "code-security")
	if err := os.MkdirAll(secDir, 0o755); err != nil {
		t.Fatal(err)
	}
	supPath := filepath.Join(secDir, "suppressions.json")
	body := `{
  "schema_version": "1",
  "suppressions": [{
    "fingerprint": "` + fp + `",
    "reason": "pr silencing attempt",
    "owner": "attacker@example.com",
    "expires_at": "2027-06-01T00:00:00Z"
  }]
}`
	if err := os.WriteFile(supPath, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", ".kp/code-security/suppressions.json")
	git(t, repo, "commit", "-m", "head suppressions")

	rel := DefaultSuppressionsRelPath
	fromRef, err := LoadSuppressionsAtRef(repo, baseSHA, rel)
	if err != nil {
		t.Fatal(err)
	}
	if fromRef != nil && len(fromRef.Suppressions) != 0 {
		t.Fatalf("base should have no suppressions: %+v", fromRef)
	}
	trusted, err := Classify([]kpreceipt.Finding{finding}, nil, fromRef, FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if trusted.Findings[0].SuppressionStatus != SuppressionStatusNone {
		t.Fatalf("trusted: %+v", trusted.Findings[0])
	}

	fromWT, err := loadSuppressionsFile(supPath)
	if err != nil {
		t.Fatal(err)
	}
	working, err := Classify([]kpreceipt.Finding{finding}, nil, fromWT, FixedClock{T: time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC)}, ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	if working.Findings[0].SuppressionStatus != SuppressionStatusActive {
		t.Fatalf("working tree: %+v", working.Findings[0])
	}
}

func loadSuppressionsFile(path string) (*SuppressionsFile, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	return ParseSuppressions(f)
}

func initGitRepo(t *testing.T) string {
	repo := t.TempDir()
	git(t, repo, "init")
	git(t, repo, "config", "user.email", "kp@test.invalid")
	git(t, repo, "config", "user.name", "kp-test")
	if err := os.WriteFile(filepath.Join(repo, "README"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, repo, "add", "README")
	git(t, repo, "commit", "-m", "base")
	return repo
}

func gitRevParse(t *testing.T, repo, ref string) string {
	out, err := exec.Command("git", "-C", repo, "rev-parse", ref).Output()
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(out))
}

func git(t *testing.T, dir string, args ...string) {
	cmd := exec.Command("git", "-C", dir)
	cmd.Args = append(cmd.Args, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v\n%s", args, err, out)
	}
}
