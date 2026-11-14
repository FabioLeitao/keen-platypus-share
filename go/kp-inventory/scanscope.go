package kpinventory

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

// Scan scope rules (file-set policy, not receipt.Scope mission mode).
const (
	ScanRuleGitTrackedUntracked = "git-tracked-and-untracked-not-ignored"
	ScanRuleGitIncludeIgnored   = "git-all-including-ignored"
	ScanRuleNonGitEnvPruned     = "non-git-env-pruned"
)

// ScanScope is the shared file set for inventory and scanner adapters (#295).
type ScanScope struct {
	Rule               string
	FileCount          int
	fileSet            map[string]struct{}
	IgnoredDirPrefixes []string // repo-relative, trailing slash when from git
}

// ScanScopeFromPaths builds a scope from an explicit repo-relative file list (tests and hermetic adapters).
func ScanScopeFromPaths(rule string, files []string) ScanScope {
	set := make(map[string]struct{}, len(files))
	for _, rel := range files {
		rel = filepath.ToSlash(filepath.Clean(strings.TrimPrefix(rel, "./")))
		if rel == "" || rel == "." {
			continue
		}
		set[rel] = struct{}{}
	}
	return ScanScope{
		Rule:      rule,
		FileCount: len(set),
		fileSet:   set,
	}
}

// ResolveScanScope builds the default scan file set for root.
func ResolveScanScope(root string, includeIgnored bool) (ScanScope, error) {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return ScanScope{}, err
	}
	if isGitRepositoryRoot(rootAbs) {
		return resolveGitScanScope(rootAbs, includeIgnored)
	}
	return resolveNonGitScanScope(rootAbs)
}

// isGitRepositoryRoot is true when root is the top-level of a git work tree (not merely inside one).
func isGitRepositoryRoot(rootAbs string) bool {
	out, err := runGitScope(rootAbs, "rev-parse", "--show-toplevel")
	if err != nil {
		return false
	}
	top, err := filepath.Abs(strings.TrimSpace(string(out)))
	if err != nil {
		return false
	}
	return top == rootAbs
}

func resolveGitScanScope(rootAbs string, includeIgnored bool) (ScanScope, error) {
	args := []string{"ls-files", "-z", "-c", "-o"}
	rule := ScanRuleGitTrackedUntracked
	if includeIgnored {
		rule = ScanRuleGitIncludeIgnored
	} else {
		args = append(args, "--exclude-standard")
	}
	out, err := runGitScope(rootAbs, args...)
	if err != nil {
		return ScanScope{}, fmt.Errorf("kp-inventory: git ls-files: %w", err)
	}
	files := parseGitNullPaths(out)
	set := make(map[string]struct{}, len(files))
	for _, rel := range files {
		if err := ValidateRepoRelativePath(rel); err != nil {
			continue
		}
		abs := filepath.Join(rootAbs, filepath.FromSlash(rel))
		info, err := os.Lstat(abs)
		if err != nil || info.IsDir() {
			continue
		}
		set[rel] = struct{}{}
	}
	var ignored []string
	if !includeIgnored {
		ignored = gitIgnoredDirectoryPrefixes(rootAbs)
	}
	return ScanScope{
		Rule:               rule,
		FileCount:          len(set),
		fileSet:            set,
		IgnoredDirPrefixes: ignored,
	}, nil
}

func gitIgnoredDirectoryPrefixes(rootAbs string) []string {
	out, err := runGitScope(rootAbs, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory")
	if err != nil {
		return nil
	}
	var dirs []string
	for _, rel := range parseGitNullPaths(out) {
		rel = strings.TrimSuffix(filepath.ToSlash(rel), "/")
		if rel == "" {
			continue
		}
		if err := ValidateRepoRelativePath(rel); err != nil {
			continue
		}
		dirs = append(dirs, rel)
	}
	sort.Strings(dirs)
	return dirs
}

func resolveNonGitScanScope(rootAbs string) (ScanScope, error) {
	report, err := Walk(rootAbs)
	if err != nil {
		return ScanScope{}, err
	}
	set := make(map[string]struct{}, len(report.Files))
	for _, rel := range report.Files {
		set[rel] = struct{}{}
	}
	return ScanScope{
		Rule:      ScanRuleNonGitEnvPruned,
		FileCount: len(set),
		fileSet:   set,
	}, nil
}

func parseGitNullPaths(out []byte) []string {
	if len(out) == 0 {
		return nil
	}
	parts := bytes.Split(out, []byte{0})
	var files []string
	for _, p := range parts {
		if len(p) == 0 {
			continue
		}
		files = append(files, filepath.ToSlash(string(p)))
	}
	sort.Strings(files)
	return files
}

func runGitScope(repoRoot string, args ...string) ([]byte, error) {
	argv := []string{"-c", "core.fsmonitor=false", "-C", repoRoot}
	argv = append(argv, args...)
	bin, err := kpgit.TrustedTool(repoRoot, "git")
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(bin, argv...) //#nosec G204 -- path is TrustedTool, outside the target
	cmd.Env = gitScopeSubprocessEnv()
	return cmd.Output()
}

func gitScopeSubprocessEnv() []string {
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

// EnforcesPathFilter reports whether findings outside the file set should be dropped.
func (s ScanScope) EnforcesPathFilter() bool {
	return s.FileCount > 0
}

// Contains reports whether repo-relative path is in the scan file set.
func (s ScanScope) Contains(repoRel string) bool {
	if s.fileSet == nil {
		return false
	}
	repoRel = filepath.ToSlash(filepath.Clean(strings.TrimPrefix(repoRel, "./")))
	_, ok := s.fileSet[repoRel]
	return ok
}

// SummaryLine is logged at end of kp-code-security run (#295).
func (s ScanScope) SummaryLine() string {
	return fmt.Sprintf("scan_scope=%s files=%d", s.Rule, s.FileCount)
}

// BanditExcludeArg returns a comma-separated -x value for ignored git directories.
//
// bandit matches -x patterns against the paths it walks, and with the adapter's default
// target "." those paths start with "./". Measured on a repository with a 654 MB git-ignored
// .venv (8863 .py files): `-x .venv` and `-x <absolute>/.venv` still walk it and hit the
// adapter timeout, while `-x ./.venv` skips it (26 s for the whole tracked tree). So every
// entry is emitted with the "./" prefix.
func (s ScanScope) BanditExcludeArg() string {
	if len(s.IgnoredDirPrefixes) == 0 {
		return ""
	}
	prefixed := make([]string, 0, len(s.IgnoredDirPrefixes))
	for _, p := range s.IgnoredDirPrefixes {
		prefixed = append(prefixed, "./"+strings.TrimPrefix(p, "./"))
	}
	return strings.Join(prefixed, ",")
}

// RuffExtendExclude returns --extend-exclude values (one dir per call).
func (s ScanScope) RuffExtendExclude() []string {
	return s.IgnoredDirPrefixes
}

// SemgrepExcludeArgs returns repeated --exclude flags.
func (s ScanScope) SemgrepExcludeArgs() []string {
	out := make([]string, 0, len(s.IgnoredDirPrefixes))
	for _, d := range s.IgnoredDirPrefixes {
		out = append(out, "--exclude", d)
	}
	return out
}

// FindPrunePaths returns absolute paths for find -path ... -prune.
func (s ScanScope) FindPrunePaths(root string) []string {
	root = filepath.Clean(root)
	out := make([]string, 0, len(s.IgnoredDirPrefixes))
	for _, rel := range s.IgnoredDirPrefixes {
		out = append(out, filepath.Join(root, filepath.FromSlash(rel)))
	}
	for _, name := range nonGitEnvDirNames {
		out = append(out, filepath.Join(root, name))
	}
	return out
}

// WalkFromScope builds a WalkReport from scope file paths (git mode) or Walk (non-git).
func WalkFromScope(root string, scope ScanScope) (WalkReport, error) {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return WalkReport{}, err
	}
	if scope.Rule == ScanRuleNonGitEnvPruned {
		return Walk(rootAbs)
	}
	return walkListedFiles(rootAbs, scope.fileSet)
}

func walkListedFiles(rootAbs string, fileSet map[string]struct{}) (WalkReport, error) {
	report := WalkReport{}
	if len(fileSet) == 0 {
		return report, nil
	}
	files := make([]string, 0, len(fileSet))
	for rel := range fileSet {
		files = append(files, rel)
	}
	sort.Strings(files)
	for _, rel := range files {
		if report.Stats.FilesSeen >= MaxWalkFiles {
			report.Stats.markTruncated(TruncationFileCount)
			break
		}
		childAbs := filepath.Join(rootAbs, filepath.FromSlash(rel))
		info, err := os.Lstat(childAbs)
		if err != nil {
			return report, err
		}
		if info.Mode()&os.ModeSymlink != 0 {
			if symlinkEscapesRoot(rootAbs, rel) {
				report.SkippedSymlinks = append(report.SkippedSymlinks, rel)
			}
			continue
		}
		if !info.Mode().IsRegular() {
			report.SkippedNonRegular = append(report.SkippedNonRegular, rel)
			continue
		}
		n, truncated, err := readRegularCapped(childAbs)
		if err != nil {
			return report, err
		}
		report.Stats.FilesSeen++
		report.Stats.BytesRead += n
		report.Files = append(report.Files, rel)
		if truncated {
			report.Stats.markTruncated(TruncationFileBytes)
		}
	}
	sort.Strings(report.Files)
	return report, nil
}
