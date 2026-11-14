package kpreview

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const tier0MonitorReport = "# tier-0 resolved without LLM"

const tier0MonitorJSON = `{"escalate_llm":false,"tier0_source":"remora","summary":"clj resolved","report_markdown":"# tier-0 resolved without LLM"}`

func writeMonitorTier0Bin(t *testing.T, dir string) {
	t.Helper()
	bin := filepath.Join(dir, "bin")
	if err := os.MkdirAll(bin, 0o755); err != nil {
		t.Fatal(err)
	}
	script := "#!/bin/sh\ncat >/dev/null\nprintf '%s\\n' '" + tier0MonitorJSON + "'\nexit 0\n"
	path := filepath.Join(bin, "kp-review-clj-tier0")
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
}

func writeMonitorTier0Repo(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	skills := filepath.Join(dir, "skills", "code-review")
	if err := os.MkdirAll(skills, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(skills, "SKILL.md"), []byte("## Hard rules\nNever.\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	writeMonitorTier0Bin(t, dir)
	initStubGitRepo(t, dir)
	return dir
}

func TestRunReviewCljTier0MonitorDoesNotEscalate(t *testing.T) {
	root := t.TempDir()
	writeMonitorTier0Bin(t, root)
	t.Setenv("PATH", filepath.Join(root, "bin")+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("KP_REVIEW_CLJ_REQUIRED", "")

	esc, report, blocked, err := RunReviewCljTier0(root, "scan", "1", "o/r", "title", "README.md")
	if err != nil {
		t.Fatal(err)
	}
	if esc || blocked {
		t.Fatalf("escalateLLM=%v strictBlocked=%v report=%q", esc, blocked, report)
	}
	if !strings.Contains(report, tier0MonitorReport) {
		t.Fatalf("report=%q", report)
	}
}
