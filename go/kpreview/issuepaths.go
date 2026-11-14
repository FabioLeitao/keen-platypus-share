package kpreview

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var (
	issueBacktickPath = regexp.MustCompile("`([^`]+)`")
	issueLinePath     = regexp.MustCompile(`(?m)^(?:\s*[-*]\s*)?([a-zA-Z0-9_./-]+\.(?:go|py|pas|sh|md|yaml|yml|json|ts|tsx|js|rs))\s*$`)
)

// ExtractPathsFromIssueBody heuristically lists repo-relative paths for optional kp-code-review (#212).
// It has no checkout, so a bare filename after a directory-qualified path always takes that directory.
func ExtractPathsFromIssueBody(body string) []string {
	return extractPathsFromIssueBody(body, nil)
}

// ExtractPathsFromIssueBodyUnder is the same list with a checkout.
// A bare filename b after directory d becomes d/b when that file exists under root,
// stays b when only the checkout root has it, and stays d/b when neither exists (#220).
func ExtractPathsFromIssueBodyUnder(body, root string) []string {
	return extractPathsFromIssueBody(body, func(rel string) bool {
		abs, err := ResolvePathUnderRoot(root, rel)
		if err != nil {
			return false
		}
		_, err = os.Stat(abs)
		return err == nil
	})
}

func extractPathsFromIssueBody(body string, exists func(rel string) bool) []string {
	seen := map[string]struct{}{}
	var out []string
	add := func(p string) {
		p = strings.TrimSpace(p)
		if p == "" || strings.Contains(p, " ") {
			return
		}
		if filepath.IsAbs(p) || strings.HasPrefix(p, "~") {
			return
		}
		if _, ok := seen[p]; ok {
			return
		}
		seen[p] = struct{}{}
		out = append(out, p)
	}
	// Consecutive backtick paths in one list share the directory of the first
	// item that has a slash (`dir/a.ps1`, `b.ps1` → dir/b.ps1). A prose gap
	// resets the prefix. A backtick that is not a repo file (IP, flag, version)
	// also resets it and is not emitted (#220).
	var dirPrefix string
	prevEnd := 0
	seenBacktick := false
	for _, loc := range issueBacktickPath.FindAllStringSubmatchIndex(body, -1) {
		if len(loc) < 4 {
			continue
		}
		if seenBacktick && !backtickListContinues(body[prevEnd:loc[0]]) {
			dirPrefix = ""
		}
		seenBacktick = true
		for _, piece := range splitBacktickPathList(body[loc[2]:loc[3]]) {
			if !pathLikeBacktick(piece) {
				dirPrefix = ""
				continue
			}
			if !strings.Contains(piece, "/") && dirPrefix != "" && bareRepoFilename(piece) {
				shared := dirPrefix + "/" + piece
				if exists == nil || exists(shared) || !exists(piece) {
					piece = shared
				}
			}
			if !knownRepoFile(piece) && !looksLikeTraversal(piece) {
				dirPrefix = ""
				continue
			}
			add(piece)
			if d := slashDir(piece); d != "" {
				dirPrefix = d
			}
		}
		prevEnd = loc[1]
	}
	for _, m := range issueLinePath.FindAllStringSubmatch(body, -1) {
		if len(m) > 1 {
			add(m[1])
		}
	}
	return out
}

// JoinTargetPaths space-joins paths for tier-0 target_path.
func JoinTargetPaths(paths []string) string {
	return strings.Join(paths, " ")
}

func splitBacktickPathList(inner string) []string {
	inner = strings.TrimSpace(inner)
	if inner == "" {
		return nil
	}
	if !strings.Contains(inner, ",") {
		return []string{inner}
	}
	var out []string
	for _, p := range strings.Split(inner, ",") {
		p = strings.TrimSpace(p)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
}

// backtickListContinues is true when only a list separator sits between two backtick spans.
func backtickListContinues(gap string) bool {
	g := strings.TrimSpace(gap)
	g = strings.Trim(g, ",;/")
	g = strings.TrimSpace(g)
	switch strings.ToLower(g) {
	case "", "and", "or", "e", "ou":
		return true
	default:
		return false
	}
}

// repoFileExt is the suffix set that counts as a cited source file.
// A bare dot (0.0.0.0, 1.2.3) is not enough (#220).
var repoFileExt = map[string]struct{}{
	".go": {}, ".py": {}, ".pas": {}, ".sh": {}, ".md": {},
	".yaml": {}, ".yml": {}, ".json": {}, ".ts": {}, ".tsx": {},
	".js": {}, ".rs": {}, ".ps1": {}, ".psm1": {},
}

func knownRepoFile(s string) bool {
	s = strings.TrimSpace(s)
	if s == "" || strings.Contains(s, " ") || strings.Contains(s, "\\") || strings.Contains(s, ":") {
		return false
	}
	ext := strings.ToLower(filepath.Ext(s))
	_, ok := repoFileExt[ext]
	return ok
}

// pathLikeBacktick is a slash path or a bare filename with a known extension.
func pathLikeBacktick(s string) bool {
	s = strings.TrimSpace(s)
	if s == "" || strings.Contains(s, " ") {
		return false
	}
	if strings.Contains(s, "/") {
		return knownRepoFile(s) || looksLikeTraversal(s)
	}
	return bareRepoFilename(s)
}

// looksLikeTraversal is true when a slash-separated segment is exactly "..".
// Those paths are extracted so ResolvePathUnderRoot can reject them in the open (#220 stays closed for bare IPs).
func looksLikeTraversal(s string) bool {
	for _, seg := range strings.Split(s, "/") {
		if seg == ".." {
			return true
		}
	}
	return false
}

func bareRepoFilename(s string) bool {
	if s == "" || strings.Contains(s, "/") || strings.Contains(s, " ") || strings.Contains(s, "\\") {
		return false
	}
	return knownRepoFile(s)
}

func slashDir(p string) string {
	p = strings.TrimSuffix(strings.TrimSpace(p), "/")
	i := strings.LastIndex(p, "/")
	if i <= 0 {
		return ""
	}
	return p[:i]
}
