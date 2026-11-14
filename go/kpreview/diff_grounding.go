package kpreview

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
)

const GroundingCodeBaseRefInvalid = "base_ref_invalid"
const GroundingCodeAmbiguousPath = "ambiguous_path"

// BaseDiffPrep is the JSON contract for kp-diff-prep (#233).
type BaseDiffPrep struct {
	OK            bool
	Grounding     string
	RepoIdentity  string
	BaseSHA       string
	HeadSHA       string
	ChangedFiles  []ChangedFile
	AddedLines    []kpconfigguard.AddedLine
	ScanPaths     []string
	IsolatedFiles []IsolatedFile
	ErrorCode     string
	ErrorDetail   string
}

// IsolatedFile is one diff path left out of review, with the reason (#372).
type IsolatedFile struct {
	Path   string
	Reason string
}

// GitDiffNameStatus lists changed paths for baseRef...HEAD (three-dot, commit range only).
func GitDiffNameStatus(root, baseRef string) ([]ChangedFile, error) {
	root = ResolveReviewRoot(root)
	baseRef = strings.TrimSpace(baseRef)
	if baseRef == "" {
		return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: "ref base vazia"}
	}
	refRange := baseRef + "...HEAD"
	cmd, err := commandOutside(root, "git", "-C", root, "diff", "--name-status", "--no-ext-diff", "--no-textconv", refRange)
	if err != nil {
		return nil, err
	}
	out, err := cmd.Output()
	if err != nil {
		if len(out) > 0 {
			return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: strings.TrimSpace(string(out))}
		}
		return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: err.Error()}
	}
	return ParseGitNameStatus(string(out)), nil
}

// GitDiffAdded lists added lines for baseRef...HEAD. Git failure is an error.
func GitDiffAdded(root, baseRef string) ([]kpconfigguard.AddedLine, error) {
	root = ResolveReviewRoot(root)
	baseRef = strings.TrimSpace(baseRef)
	if baseRef == "" {
		return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: "ref base vazia"}
	}
	refRange := baseRef + "...HEAD"
	cmd, err := commandOutside(root, "git", "-C", root, "diff", "-U0", "--no-ext-diff", "--no-textconv", refRange)
	if err != nil {
		return nil, err
	}
	out, err := cmd.Output()
	if err != nil {
		if len(out) > 0 {
			return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: strings.TrimSpace(string(out))}
		}
		return nil, &GroundingError{Code: GroundingCodeBaseRefInvalid, Detail: err.Error()}
	}
	return kpconfigguard.ParseUnifiedAdded(string(out)), nil
}

// ParseGitNameStatus parses `git diff --name-status` lines (including renames).
func ParseGitNameStatus(text string) []ChangedFile {
	var out []ChangedFile
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		parts := strings.Split(line, "\t")
		if len(parts) < 2 {
			continue
		}
		status := strings.TrimSpace(parts[0])
		name := strings.TrimSpace(parts[len(parts)-1])
		if len(parts) >= 3 && strings.HasPrefix(strings.ToUpper(status), "R") {
			status = "renamed"
		}
		out = append(out, ChangedFile{Status: status, Filename: filepath.ToSlash(name)})
	}
	return out
}

// PrepareBaseDiff resolves SHAs, changed files, repo identity, and grounding (#233).
func PrepareBaseDiff(root, baseRef, repoFlag string, diffOnly bool) BaseDiffPrep {
	out := BaseDiffPrep{Grounding: GroundingFull, ScanPaths: []string{}}
	root = ResolveReviewRoot(root)
	if out.ScanPaths == nil {
		out.ScanPaths = []string{}
	}
	identity, err := resolveBaseRepoIdentity(root, repoFlag)
	if err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	out.RepoIdentity = identity
	baseSHA, err := gitRevParseCommit(root, baseRef)
	if err != nil {
		out.OK = false
		out.ErrorCode = GroundingCodeBaseRefInvalid
		out.ErrorDetail = err.Error()
		return out
	}
	headSHA, err := gitRevParseCommit(root, "HEAD")
	if err != nil {
		out.OK = false
		out.ErrorCode = GroundingCodeCheckoutMissing
		out.ErrorDetail = err.Error()
		return out
	}
	out.BaseSHA = baseSHA
	out.HeadSHA = headSHA
	changed, err := GitDiffNameStatus(root, baseRef)
	if err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	grounded := groundChangedFiles(root, changed, diffOnly)
	out.Grounding = grounded.Grounding
	out.ChangedFiles = grounded.ChangedFiles
	out.ScanPaths = grounded.ScanPaths
	out.IsolatedFiles = grounded.IsolatedFiles
	if !grounded.OK {
		out.OK = false
		out.ErrorCode = grounded.ErrorCode
		out.ErrorDetail = grounded.ErrorDetail
		return out
	}
	added, err := GitDiffAdded(root, baseRef)
	if err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	out.AddedLines = added
	out.OK = true
	return out
}

func groundChangedFiles(root string, changed []ChangedFile, diffOnly bool) BaseDiffPrep {
	out := BaseDiffPrep{Grounding: GroundingFull, ChangedFiles: changed, ScanPaths: scanPathsOf(changed)}
	if diffOnly {
		out.Grounding = GroundingDiffOnly
		out.OK = true
		return out
	}
	keep, isolated, err := filterAmbiguousChangedFiles(root, changed)
	if err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	named, err := nameIsolatedFiles(root, isolated)
	if err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	out.IsolatedFiles = named
	if len(isolated) > 0 && reviewableChanged(keep) == 0 {
		out.OK = false
		fillGroundingErr(&out, ambiguousBareError(root, isolated[0].Filename))
		return out
	}
	out.ChangedFiles = keep
	out.ScanPaths = scanPathsOf(keep)
	if err := validateBaseChangedFilesExist(root, keep); err != nil {
		out.OK = false
		fillGroundingErr(&out, err)
		return out
	}
	out.OK = true
	return out
}

func nameIsolatedFiles(root string, isolated []ChangedFile) ([]IsolatedFile, error) {
	if len(isolated) == 0 {
		return nil, nil
	}
	out := make([]IsolatedFile, 0, len(isolated))
	for _, f := range isolated {
		n, err := countTrackedPathsWithBasename(root, f.Filename)
		if err != nil {
			return nil, err
		}
		out = append(out, IsolatedFile{
			Path:   f.Filename,
			Reason: fmt.Sprintf("caminho ambíguo: %d rastreados", n),
		})
	}
	return out, nil
}

func reviewableChanged(files []ChangedFile) int {
	n := 0
	for _, f := range files {
		if !ChangedFileRemoved(f) {
			n++
		}
	}
	return n
}

func scanPathsOf(files []ChangedFile) []string {
	out := []string{}
	for _, f := range files {
		if !ChangedFileRemoved(f) {
			out = append(out, f.Filename)
		}
	}
	return out
}

func fillGroundingErr(out *BaseDiffPrep, err error) {
	var ge *GroundingError
	if errors.As(err, &ge) {
		out.ErrorCode = ge.Code
		out.ErrorDetail = ge.Detail
	} else {
		out.ErrorCode = GroundingCodeCheckoutMissing
		out.ErrorDetail = err.Error()
	}
}

func resolveBaseRepoIdentity(root, repoFlag string) (string, error) {
	root = ResolveReviewRoot(root)
	repoFlag = NormalizeGitHubRepo(repoFlag)
	inside, err := gitInsideWorkTree(root)
	if err != nil || !inside {
		return "", &GroundingError{
			Code:   GroundingCodeCheckoutMissing,
			Detail: "checkout não é um repositório git",
		}
	}
	origin, err := gitOriginURL(root)
	if err != nil {
		origin = ""
	}
	slug, githubOrigin := ParseGitHubRepoFromRemote(origin)
	if repoFlag != "" {
		if !strings.Contains(repoFlag, "/") {
			return "", &GroundingError{Code: GroundingCodeRepoMismatch, Detail: "--repo inválido"}
		}
		if err := requireGitHubRepoOrigin(root, repoFlag); err != nil {
			return "", err
		}
		return repoFlag, nil
	}
	if githubOrigin {
		if err := requireGitHubRepoOrigin(root, slug); err != nil {
			return "", err
		}
		return slug, nil
	}
	rootCommit, err := gitRevParseCommit(root, "HEAD")
	if err != nil {
		return "", &GroundingError{Code: GroundingCodeCheckoutMissing, Detail: err.Error()}
	}
	// First commit on an empty repo is HEAD; use rev-list --max-parents=0 for true root when needed.
	if rc, err := gitRootCommitSHA(root); err == nil && rc != "" {
		rootCommit = rc
	}
	return "local:" + rootCommit, nil
}

func gitRootCommitSHA(root string) (string, error) {
	cmd, err := commandOutside(root, "git", "-C", root, "rev-list", "--max-parents=0", "HEAD")
	if err != nil {
		return "", err
	}
	out, err := cmd.Output()
	if err != nil {
		return "", err
	}
	lines := strings.Split(strings.TrimSpace(string(out)), "\n")
	if len(lines) == 0 || lines[0] == "" {
		return "", fmt.Errorf("rev-list root vazio")
	}
	return strings.TrimSpace(lines[len(lines)-1]), nil
}

func gitRevParseCommit(root, ref string) (string, error) {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return "", fmt.Errorf("ref vazia")
	}
	cmd, err := commandOutside(root, "git", "-C", root, "rev-parse", "--verify", ref+"^{commit}")
	if err != nil {
		return "", err
	}
	out, err := cmd.Output()
	if err != nil {
		return "", fmt.Errorf("git rev-parse %s: %s", ref, strings.TrimSpace(string(out)))
	}
	return strings.TrimSpace(string(out)), nil
}

func validateBaseChangedFilesExist(root string, files []ChangedFile) error {
	root = ResolveReviewRoot(root)
	for _, f := range files {
		if ChangedFileRemoved(f) {
			continue
		}
		fpath := filepath.Join(root, filepath.FromSlash(f.Filename))
		st, err := os.Stat(fpath)
		if err != nil || st.IsDir() {
			return &GroundingError{
				Code:   GroundingCodeCheckoutMissing,
				Detail: fmt.Sprintf("arquivo do diff ausente no checkout: %s", f.Filename),
			}
		}
	}
	return nil
}

func validateAmbiguousBareBasenames(root string, files []ChangedFile) error {
	_, isolated, err := filterAmbiguousChangedFiles(root, files)
	if err != nil {
		return err
	}
	if len(isolated) == 0 {
		return nil
	}
	return ambiguousBareError(root, isolated[0].Filename)
}

func filterAmbiguousChangedFiles(root string, files []ChangedFile) (keep, isolated []ChangedFile, err error) {
	root = ResolveReviewRoot(root)
	tracked, err := trackedPaths(root)
	if err != nil {
		return nil, nil, err
	}
	for _, f := range files {
		if ChangedFileRemoved(f) || !citedPathIsAmbiguous(tracked, f.Filename) {
			keep = append(keep, f)
			continue
		}
		isolated = append(isolated, f)
	}
	return keep, isolated, nil
}

func ambiguousBareError(root, name string) error {
	n, err := countTrackedPathsWithBasename(root, name)
	if err != nil {
		return err
	}
	return &GroundingError{
		Code:   GroundingCodeAmbiguousPath,
		Detail: fmt.Sprintf("caminho ambíguo no checkout: %s (%d arquivos rastreados com esse nome)", name, n),
	}
}

// citedPathIsAmbiguous is true only when the cited path is not one tracked file.
// Git's exact name for the root README (README.md) stays unique even when other
// README.md files live in subdirectories. A bare name that matches several
// tracked paths, and is not itself one of them, does not resolve.
func citedPathIsAmbiguous(tracked []string, name string) bool {
	name = filepath.ToSlash(strings.TrimSpace(name))
	if name == "" || strings.Contains(name, "/") {
		return false
	}
	exact := 0
	baseHits := 0
	for _, p := range tracked {
		p = filepath.ToSlash(strings.TrimSpace(p))
		if p == "" {
			continue
		}
		if p == name {
			exact++
		}
		if filepath.Base(p) == name {
			baseHits++
		}
	}
	if exact == 1 {
		return false
	}
	return baseHits > 1
}

func trackedPaths(root string) ([]string, error) {
	cmd, err := commandOutside(root, "git", "-C", root, "ls-files")
	if err != nil {
		return nil, err
	}
	out, err := cmd.Output()
	if err != nil {
		return nil, err
	}
	var paths []string
	for _, line := range strings.Split(string(out), "\n") {
		line = filepath.ToSlash(strings.TrimSpace(line))
		if line == "" {
			continue
		}
		paths = append(paths, line)
	}
	return paths, nil
}

func countTrackedPathsWithBasename(root, base string) (int, error) {
	paths, err := trackedPaths(root)
	if err != nil {
		return 0, err
	}
	count := 0
	for _, line := range paths {
		if filepath.Base(line) == base {
			count++
		}
	}
	return count, nil
}
