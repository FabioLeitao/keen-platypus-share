package kpreview

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func repoRootFromTest(t *testing.T) string {
	t.Helper()
	_, f, _, _ := runtime.Caller(0)
	return filepath.Clean(filepath.Join(filepath.Dir(f), "..", ".."))
}

func writeTier0ExitStubRepo(t *testing.T) string {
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
	bin := filepath.Join(dir, "bin")
	if err := os.MkdirAll(bin, 0o755); err != nil {
		t.Fatal(err)
	}
	stub := "#!/bin/sh\nexit 1\n"
	stubPath := filepath.Join(bin, "kp-review-clj-tier0")
	if err := os.WriteFile(stubPath, []byte(stub), 0o755); err != nil {
		t.Fatal(err)
	}
	initStubGitRepo(t, dir)
	return dir
}

func initStubGitRepo(t *testing.T, dir string) {
	t.Helper()
	cmds := [][]string{
		{"init"},
		{"config", "user.email", "t@test.local"},
		{"config", "user.name", "t"},
		{"add", "README.md"},
		{"commit", "-m", "init"},
		{"remote", "add", "origin", "https://github.com/DataBoar/example.git"},
	}
	for _, args := range cmds {
		cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("git %v: %v %s", args, err, out)
		}
	}
	head, err := exec.Command("git", "-C", dir, "rev-parse", "HEAD").Output()
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_GH_STUB_HEAD_REF", strings.TrimSpace(string(head)))
}

func TestStrictTier0CatalogMatchesProbes(t *testing.T) {
	if len(StrictTier0Entrypoint) != 5 {
		t.Fatalf("StrictTier0Entrypoint has %d rows — update TestStrictTier0RequiredBlocksAllEntrypoints probes", len(StrictTier0Entrypoint))
	}
}

func TestStrictTier0RequiredBlocksAllEntrypoints(t *testing.T) {
	t.Setenv("KP_REVIEW_CLJ_REQUIRED", "1")
	t.Setenv("KP_REVIEW_SKIP_CLJ", "")

	root := writeTier0ExitStubRepo(t)

	type probe struct {
		id string
		fn func(*testing.T) (strictBlocked, continuedToLLM bool)
	}
	probes := []probe{
		{
			id: StrictTier0Entrypoint[1], // go/kpreview.RunReviewCljTier0
			fn: func(t *testing.T) (bool, bool) {
				_, _, blocked, _ := RunReviewCljTier0(root, "scan", "1", "o/r", "title", "README.md")
				return blocked, false
			},
		},
		{
			id: StrictTier0Entrypoint[4], // tui interpreter
			fn: func(t *testing.T) (bool, bool) {
				err := exec.Command("sh", "-c", "exit 1").Run()
				var exitErr *exec.ExitError
				if !errors.As(err, &exitErr) {
					t.Fatalf("expected exit error: %v", err)
				}
				esc, blocked, _ := InterpretReviewCljTier0Exit(exitErr, true, nil)
				return blocked, esc && !blocked
			},
		},
		{
			id: StrictTier0Entrypoint[2], // kp-review-phased
			fn: func(t *testing.T) (bool, bool) {
				return probeGoReviewCLI(t, "kp-review-phased", []string{"--pr", "1", "--repo", "DataBoar/example"}, root)
			},
		},
		{
			id: StrictTier0Entrypoint[3], // kp-issue-triage
			fn: func(t *testing.T) (bool, bool) {
				return probeGoReviewCLI(t, "kp-issue-triage", []string{"--issue", "1", "--repo", "DataBoar/example"}, root)
			},
		},
		{
			id: StrictTier0Entrypoint[0], // fpc kp-review
			fn: func(t *testing.T) (bool, bool) {
				return probeKpReviewPas(t, root)
			},
		},
	}
	if len(probes) != len(StrictTier0Entrypoint) {
		t.Fatalf("probe count %d != catalog %d", len(probes), len(StrictTier0Entrypoint))
	}
	for _, p := range probes {
		t.Run(p.id, func(t *testing.T) {
			blocked, llm := p.fn(t)
			if !blocked || llm {
				t.Fatalf("must strict-block without LLM continuation: blocked=%v continuedLLM=%v", blocked, llm)
			}
		})
	}
}

// skipIfNativeMissing: bin/kp-* are thin dispatchers checked into the tree; the compiled FPC binary behind them
// exists only after scripts/build-native-bins.sh. The go job of CI builds no FPC, so there the dispatcher answers
// "binário nativo não encontrado" and the probe cannot say anything about the entrypoint (the bats job, which
// builds the natives, covers it). check-all sets KP_TEST_REQUIRE_NATIVES=1: the local gate never skips silently.
func skipIfNativeMissing(t *testing.T, name, combined string) {
	t.Helper()
	if !strings.Contains(combined, "binário nativo não encontrado") {
		return
	}
	if os.Getenv("KP_TEST_REQUIRE_NATIVES") == "1" {
		t.Fatalf("%s: native binary not built but KP_TEST_REQUIRE_NATIVES=1: %s", name, combined)
	}
	t.Skipf("%s: native binary not built (run scripts/build-native-bins.sh to exercise this entrypoint)", name)
}

func probeGoReviewCLI(t *testing.T, binName string, args []string, stubRoot string) (strictBlocked, continuedToLLM bool) {
	t.Helper()
	repo := repoRootFromTest(t)
	bin := filepath.Join(repo, "bin", binName)
	if st, err := os.Stat(bin); err != nil || st.IsDir() {
		t.Skipf("%s not built at %s", binName, bin)
	}
	stubBin := filepath.Join(repo, "tests", "fixtures", "bin-stubs")
	cmd := exec.Command(bin, args...)
	cmd.Env = append(os.Environ(),
		"KP_REVIEW_CLJ_REQUIRED=1",
		"KP_BIN="+filepath.Join(stubRoot, "bin"),
		"KP_REVIEW_ROOT="+stubRoot,
		"PATH="+stubBin+string(os.PathListSeparator)+os.Getenv("PATH"),
		"HOME="+t.TempDir(),
		"KP_GH_STUB_LOG="+filepath.Join(t.TempDir(), "gh.log"),
		"KP_GH_STUB_PR_FILE=README.md",
		"KP_CODE_REVIEW_GITLEAKS_BIN="+filepath.Join(repo, "scripts", ".cache", "gitleaks"),
		"KP_GH_STUB_ISSUE_BODY=scan ./README.md",
		"OLLAMA_URL=http://127.0.0.1:1/must-not-run",
	)
	out, err := cmd.CombinedOutput()
	combined := string(out)
	skipIfNativeMissing(t, binName, combined)
	if err == nil {
		return false, true
	}
	if strings.Contains(combined, "KP_REVIEW_CLJ_REQUIRED=1") && strings.Contains(combined, "tier-0") {
		return true, false
	}
	if strings.Contains(combined, "tier-0 indisponível") {
		return true, false
	}
	t.Fatalf("%s: unexpected outcome err=%v out=%q", binName, err, combined)
	return false, false
}

func probeKpReviewPas(t *testing.T, stubRoot string) (strictBlocked, continuedToLLM bool) {
	t.Helper()
	repo := repoRootFromTest(t)
	bin := filepath.Join(repo, "bin", "kp-review")
	if st, err := os.Stat(bin); err != nil || st.IsDir() {
		t.Skip("kp-review binary not built")
	}
	readme := filepath.Join(stubRoot, "README.md")
	if err := os.WriteFile(readme, []byte("x\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(bin, readme, "--profile", "stub-profile", "--model", "stub:latest")
	cmd.Env = append(os.Environ(),
		"KP_REVIEW_CLJ_REQUIRED=1",
		"KP_ROOT="+stubRoot,
		"PATH="+filepath.Join(repo, "tests", "fixtures", "bin-stubs")+string(os.PathListSeparator)+os.Getenv("PATH"),
	)
	out, err := cmd.CombinedOutput()
	combined := string(out)
	skipIfNativeMissing(t, "kp-review", combined)
	if err == nil || !strings.Contains(combined, "prompt único foi aposentada") {
		t.Fatalf("kp-review bare path must refuse without an LLM call: err=%v out=%q", err, combined)
	}
	return probeGoReviewCLI(t, "kp-review", []string{"--pr", "1", "--repo", "DataBoar/example"}, stubRoot)
}

func TestInterpretReviewCljTier0ExitStrictOnFailure(t *testing.T) {
	err := exec.Command("sh", "-c", "exit 1").Run()
	var exitErr *exec.ExitError
	if !errors.As(err, &exitErr) {
		t.Fatalf("expected exit error: %v", err)
	}
	esc, blocked, _ := InterpretReviewCljTier0Exit(exitErr, true, nil)
	if !blocked || !esc {
		t.Fatalf("esc=%v blocked=%v", esc, blocked)
	}
	esc, blocked, _ = InterpretReviewCljTier0Exit(exitErr, false, nil)
	if blocked || !esc {
		t.Fatalf("fail-open esc=%v blocked=%v", esc, blocked)
	}
}
