package kpreview

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

const (
	GroundingFull     = "full"
	GroundingDiffOnly = "diff_only"

	GroundingCodeCheckoutMissing = "checkout_missing"
	GroundingCodeRepoMismatch    = "repo_mismatch"
	GroundingCodeRefMismatch     = "ref_mismatch"
)

// GroundingError is a structured pre-review failure (#212 / #215 consensus).
type GroundingError struct {
	Code   string
	Detail string
}

func (e *GroundingError) Error() string {
	return fmt.Sprintf("%s: %s", e.Code, e.Detail)
}

// Canonical GitHub SSH is git@github.com:owner/repo (port 22). A numeric port
// (ssh.github.com:443) is accepted only so a leftover remote still parses.
var githubRepoRE = regexp.MustCompile(`(?i)github\.com(?::\d+)?[:/]([^/]+)/([^/]+?)(?:\.git)?$`)

// ResolveReviewRoot prefers KP_REVIEW_ROOT for checkout identity and PR file paths.
func ResolveReviewRoot(fallback string) string {
	if r := strings.TrimSpace(os.Getenv("KP_REVIEW_ROOT")); r != "" {
		return filepath.Clean(r)
	}
	return filepath.Clean(fallback)
}

// NormalizeGitHubRepo lowercases owner/repo slugs for comparison.
func NormalizeGitHubRepo(slug string) string {
	return strings.ToLower(strings.TrimSpace(slug))
}

// ParseGitHubRepoFromRemote extracts owner/repo from an origin URL.
func ParseGitHubRepoFromRemote(raw string) (slug string, ok bool) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", false
	}
	if m := githubRepoRE.FindStringSubmatch(raw); len(m) == 3 {
		return NormalizeGitHubRepo(m[1] + "/" + m[2]), true
	}
	if i := strings.Index(raw, "github.com/"); i >= 0 {
		rest := strings.TrimPrefix(raw[i+len("github.com/"):], "/")
		rest = strings.TrimSuffix(rest, ".git")
		parts := strings.SplitN(rest, "/", 3)
		if len(parts) >= 2 && parts[0] != "" && parts[1] != "" {
			return NormalizeGitHubRepo(parts[0] + "/" + parts[1]), true
		}
	}
	return "", false
}

// ChangedFile is one row from `gh api repos/.../pulls/N/files` (#221).
// Status is GitHub's file status (added, modified, removed, renamed, …).
// A line without a tab is a legacy filename-only row; those still require the file to exist.
type ChangedFile struct {
	Status   string
	Filename string
}

// ParseChangedFiles splits `status\tfilename` lines. A line without a tab is filename-only.
func ParseChangedFiles(changed string) []ChangedFile {
	var out []ChangedFile
	for _, line := range strings.Split(changed, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		status, name, ok := strings.Cut(line, "\t")
		if !ok {
			out = append(out, ChangedFile{Filename: line})
			continue
		}
		out = append(out, ChangedFile{
			Status:   strings.TrimSpace(status),
			Filename: strings.TrimSpace(name),
		})
	}
	return out
}

// ChangedFileRemoved reports a PR file that is absent on the head checkout (#221).
func ChangedFileRemoved(f ChangedFile) bool {
	s := strings.ToLower(strings.TrimSpace(f.Status))
	return s == "removed" || s == "d" || s == "deleted"
}

// ValidatePRReviewGrounding enforces checkout/repo/ref before tier-0 or LLM (full mode only).
func ValidatePRReviewGrounding(root, repo, prNumber string, changedFiles []ChangedFile) error {
	root = ResolveReviewRoot(root)
	expected := NormalizeGitHubRepo(repo)
	if expected == "" || !strings.Contains(expected, "/") {
		return &GroundingError{Code: GroundingCodeRepoMismatch, Detail: "--repo inválido"}
	}
	if err := requireGitHubRepoOrigin(root, expected); err != nil {
		return err
	}
	for _, f := range changedFiles {
		if ChangedFileRemoved(f) {
			continue
		}
		name := f.Filename
		fpath := filepath.Join(root, filepath.FromSlash(name))
		st, err := os.Stat(fpath)
		if err != nil || st.IsDir() {
			return &GroundingError{
				Code:   GroundingCodeCheckoutMissing,
				Detail: fmt.Sprintf("arquivo do PR ausente no checkout: %s", name),
			}
		}
	}
	head, err := gitHead(root)
	if err != nil {
		return &GroundingError{Code: GroundingCodeCheckoutMissing, Detail: err.Error()}
	}
	prHead, err := ghPRHeadOID(root, repo, prNumber)
	if err != nil {
		return &GroundingError{Code: GroundingCodeCheckoutMissing, Detail: "gh pr view headRefOid: " + err.Error()}
	}
	if !strings.EqualFold(strings.TrimSpace(head), strings.TrimSpace(prHead)) {
		return &GroundingError{
			Code:   GroundingCodeRefMismatch,
			Detail: fmt.Sprintf("HEAD local %s != PR head %s (gh pr checkout ou merge ref)", shortSHA(head), shortSHA(prHead)),
		}
	}
	return nil
}

// ValidateIssueReviewGrounding checks origin identity and optional scan paths (full mode).
func ValidateIssueReviewGrounding(root, repo string, scanPaths []string) error {
	root = ResolveReviewRoot(root)
	expected := NormalizeGitHubRepo(repo)
	if err := requireGitHubRepoOrigin(root, expected); err != nil {
		return err
	}
	for _, rel := range scanPaths {
		fpath := filepath.Join(root, filepath.FromSlash(rel))
		if _, err := os.Stat(fpath); err != nil {
			return &GroundingError{
				Code:   GroundingCodeCheckoutMissing,
				Detail: fmt.Sprintf("path citado ausente no checkout: %s", rel),
			}
		}
	}
	return nil
}

func requireGitHubRepoOrigin(root, expected string) error {
	inside, err := gitInsideWorkTree(root)
	if err != nil || !inside {
		return &GroundingError{
			Code:   GroundingCodeCheckoutMissing,
			Detail: "checkout não é um repositório git (use gh pr checkout ou --diff-only)",
		}
	}
	origin, err := gitOriginURL(root)
	if err != nil {
		return &GroundingError{Code: GroundingCodeRepoMismatch, Detail: err.Error()}
	}
	slug, ok := ParseGitHubRepoFromRemote(origin)
	if !ok {
		return &GroundingError{Code: GroundingCodeRepoMismatch, Detail: "origin não reconhecido: " + origin}
	}
	if slug != expected {
		return &GroundingError{
			Code:   GroundingCodeRepoMismatch,
			Detail: fmt.Sprintf("origin %q != --repo %q", slug, expected),
		}
	}
	return nil
}

func shortSHA(s string) string {
	s = strings.TrimSpace(s)
	if len(s) <= 12 {
		return s
	}
	return s[:12]
}

func gitInsideWorkTree(root string) (bool, error) {
	cmd, err := commandOutside(root, "git", "-C", root, "rev-parse", "--is-inside-work-tree")
	if err != nil {
		return false, err
	}
	out, err := cmd.Output()
	if err != nil {
		return false, err
	}
	return strings.TrimSpace(string(out)) == "true", nil
}

func gitOriginURL(root string) (string, error) {
	cmd, err := commandOutside(root, "git", "-C", root, "remote", "get-url", "origin")
	if err != nil {
		return "", err
	}
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("git remote get-url origin: %w", err)
	}
	return strings.TrimSpace(string(out)), nil
}

func gitHead(root string) (string, error) {
	cmd, err := commandOutside(root, "git", "-C", root, "rev-parse", "HEAD")
	if err != nil {
		return "", err
	}
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("git rev-parse HEAD: %w", err)
	}
	return strings.TrimSpace(string(out)), nil
}

func ghPRHeadOID(root, repo, prNumber string) (string, error) {
	cmd, err := commandOutside(root, "gh", "pr", "view", prNumber, "--repo", repo, "--json", "headRefOid", "--jq", ".headRefOid")
	if err != nil {
		return "", err
	}
	out, err := cmd.Output()
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(out)), nil
}
