package kpreview

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// ResolvePathUnderRoot maps a repo-relative path to the resolved absolute path
// confined to root. The caller opens that path, not the lexical one. Absolute
// paths, ~ prefixes, and traversal outside root are rejected (#212 security).
func ResolvePathUnderRoot(root, rel string) (string, error) {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return "", err
	}
	rel = strings.TrimSpace(rel)
	if rel == "" {
		return "", fmt.Errorf("empty path")
	}
	if filepath.IsAbs(rel) {
		return "", fmt.Errorf("absolute path not allowed")
	}
	if strings.HasPrefix(rel, "~") {
		return "", fmt.Errorf("home-relative path not allowed")
	}
	if strings.Contains(rel, "\\") {
		return "", fmt.Errorf("backslash not allowed in repo-relative path")
	}
	cleanRel := filepath.Clean(rel)
	for _, part := range strings.Split(cleanRel, string(filepath.Separator)) {
		if part == ".." {
			return "", fmt.Errorf("path traversal not allowed")
		}
	}
	abs := filepath.Clean(filepath.Join(rootAbs, cleanRel))
	relToRoot, err := filepath.Rel(rootAbs, abs)
	if err != nil {
		return "", err
	}
	if relToRoot == ".." || strings.HasPrefix(relToRoot, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("path escapes repository root")
	}
	// The lexical check above cannot see a symlink that lives inside the checkout and points outside it.
	real, err := resolveExisting(abs)
	if err != nil {
		return "", fmt.Errorf("path cannot be resolved: %w", err)
	}
	rootReal, err := filepath.EvalSymlinks(rootAbs)
	if err != nil {
		return "", err
	}
	realRel, err := filepath.Rel(rootReal, real)
	if err != nil || realRel == ".." || strings.HasPrefix(realRel, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("path escapes repository root through a symlink")
	}
	// Return the resolved path. The lexical path can be swapped for another
	// symlink before a later open.
	return real, nil
}

// resolveExisting resolves the symlinks of the longest existing prefix of p and appends the rest, so a path that
// does not exist yet is still judged by where its existing parent really is. A loop or a dangling link is an error.
func resolveExisting(p string) (string, error) {
	cur, rest := p, ""
	for {
		_, err := os.Lstat(cur)
		if err == nil {
			real, err := filepath.EvalSymlinks(cur)
			if err != nil {
				return "", err
			}
			return filepath.Join(real, rest), nil
		}
		if !os.IsNotExist(err) {
			return "", err
		}
		parent := filepath.Dir(cur)
		if parent == cur {
			return p, nil
		}
		rest = filepath.Join(filepath.Base(cur), rest)
		cur = parent
	}
}

// FilterScanPathsUnderRoot keeps only paths that resolve under root; returns repo-relative forms.
func FilterScanPathsUnderRoot(root string, paths []string) []string {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return nil
	}
	var safe []string
	seen := map[string]struct{}{}
	for _, p := range paths {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		abs, err := ResolvePathUnderRoot(rootAbs, p)
		if err != nil {
			continue
		}
		rel, err := filepath.Rel(rootAbs, abs)
		if err != nil {
			continue
		}
		rel = filepath.ToSlash(rel)
		if _, ok := seen[rel]; ok {
			continue
		}
		seen[rel] = struct{}{}
		safe = append(safe, rel)
	}
	return safe
}
