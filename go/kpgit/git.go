package kpgit

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"unicode"
)

// testRunGit, when set, replaces the git subprocess. Tests only.
var testRunGit func(repoRoot string, args ...string) ([]byte, error)

func runGit(repoRoot string, args ...string) ([]byte, error) {
	if testRunGit != nil {
		return testRunGit(repoRoot, args...)
	}
	argv := []string{"-c", "core.fsmonitor=false", "-C", repoRoot}
	argv = append(argv, args...)
	bin, err := TrustedTool(repoRoot, "git")
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(bin, argv...) //#nosec G204 -- git path is TrustedTool, resolved outside the target; argv is fixed subcommands
	cmd.Env = gitSubprocessEnv()
	var stderr strings.Builder
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		var ee *exec.ExitError
		if errors.As(err, &ee) {
			return out, ee
		}
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = strings.TrimSpace(string(out))
		}
		return out, fmt.Errorf("git %s: %s", strings.Join(args, " "), msg)
	}
	return out, nil
}

// TrustedTool resolves name with LookPath and refuses a result that lives
// inside root. The returned path is absolute.
func TrustedTool(root, name string) (string, error) {
	found, err := exec.LookPath(name)
	if err != nil {
		return "", fmt.Errorf("kpgit: %s: %w", name, err)
	}
	abs, err := filepath.Abs(found)
	if err != nil {
		return "", err
	}
	real, err := filepath.EvalSymlinks(abs)
	if err != nil {
		return "", err
	}
	rootAbs, err := filepath.Abs(root)
	if err != nil {
		return "", err
	}
	rootReal, err := filepath.EvalSymlinks(rootAbs)
	if err != nil {
		return "", err
	}
	rel, err := filepath.Rel(rootReal, real)
	if err != nil {
		return "", err
	}
	if rel == "." || (rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))) {
		return "", fmt.Errorf("kpgit: %s resolves inside the target", name)
	}
	return real, nil
}

func gitSubprocessEnv() []string {
	out := make([]string, 0, 32)
	for _, kv := range os.Environ() {
		name, _, ok := strings.Cut(kv, "=")
		if !ok || strings.HasPrefix(name, "GIT_") {
			continue
		}
		out = append(out, kv)
	}
	out = append(out,
		"LC_ALL=C",
		"LANG=C",
		"GIT_TERMINAL_PROMPT=0",
		"GIT_CONFIG_NOSYSTEM=1",
		"GIT_CONFIG_GLOBAL=/dev/null",
	)
	return out
}

func gitExitedNonZero(err error) bool {
	var ee *exec.ExitError
	return errors.As(err, &ee) && ee.ExitCode() != 0
}

func validateGitRef(ref string) error {
	if ref == "" {
		return fmt.Errorf("empty ref")
	}
	if strings.HasPrefix(ref, "-") {
		return fmt.Errorf("ref must not start with '-'")
	}
	if strings.Contains(ref, ":") {
		return fmt.Errorf("ref must not contain ':'")
	}
	if strings.IndexFunc(ref, unicode.IsSpace) >= 0 {
		return fmt.Errorf("ref must not contain whitespace")
	}
	for _, r := range ref {
		if r < 0x20 || r == 0x7f {
			return fmt.Errorf("ref must not contain control characters")
		}
	}
	return nil
}

func gitRevParseCommit(repoRoot, ref string) (string, error) {
	out, err := runGit(repoRoot, "rev-parse", "--verify", "--quiet", "--end-of-options", ref+"^{commit}")
	if err != nil {
		return "", fmt.Errorf("kpgit: git rev-parse %s: %w", ref, err)
	}
	return strings.TrimSpace(string(out)), nil
}

// PathExistsAtRef reports whether repoRelPath exists in the tree at ref.
func PathExistsAtRef(repoRoot, ref, repoRelPath string) (bool, error) {
	err := runGitCatFileExists(repoRoot, ref, repoRelPath)
	if err == nil {
		return true, nil
	}
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	return false, err
}

func runGitCatFileExists(repoRoot, ref, repoRelPath string) error {
	spec := ref + ":" + repoRelPath
	_, err := runGit(repoRoot, "cat-file", "-e", "--end-of-options", spec)
	if err != nil && gitExitedNonZero(err) {
		return os.ErrNotExist
	}
	return err
}

// PathUnchangedSinceRef reports whether the working tree path matches ref for repoRelPath.
func PathUnchangedSinceRef(repoRoot, ref, repoRelPath string) (bool, error) {
	_, err := runGit(repoRoot, "diff", "--quiet", "--no-ext-diff", "--no-textconv", "--end-of-options", ref, "--", repoRelPath)
	if err == nil {
		return true, nil
	}
	if gitExitedNonZero(err) {
		return false, nil
	}
	return false, err
}
