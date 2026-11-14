package kpprivacy

import (
	"fmt"
	"path/filepath"
	"sort"
	"strings"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

var dataFileExtensions = []string{".csv", ".json", ".sql", ".log", ".txt"}

// scopedPathsFromInventory collects repo-relative paths for the plan signal ids.
func scopedPathsFromInventory(inv kpinventory.Document, signalIDs []string) []string {
	if len(signalIDs) == 0 {
		return nil
	}
	want := make(map[string]struct{}, len(signalIDs))
	for _, id := range signalIDs {
		want[id] = struct{}{}
	}
	var out []string
	for _, sig := range inv.Signals {
		if sig.Category != "data" {
			continue
		}
		if _, ok := want[sig.ID]; !ok {
			continue
		}
		out = append(out, sig.Paths...)
	}
	return uniqueSortedRelPaths(out)
}

func uniqueSortedRelPaths(in []string) []string {
	seen := make(map[string]struct{})
	var out []string
	for _, p := range in {
		p = filepath.ToSlash(strings.TrimSpace(p))
		if p == "" {
			continue
		}
		if _, ok := seen[p]; ok {
			continue
		}
		seen[p] = struct{}{}
		out = append(out, p)
	}
	sort.Strings(out)
	return out
}

// validateScopedPaths rejects traversal and paths that resolve outside repoRoot.
func validateScopedPaths(repoRoot string, relPaths []string) error {
	repoRoot, err := filepath.Abs(repoRoot)
	if err != nil {
		return err
	}
	repoRoot = filepath.Clean(repoRoot)
	for _, rel := range relPaths {
		rel = filepath.ToSlash(strings.TrimSpace(rel))
		if rel == "" {
			return fmt.Errorf("kp-privacy: empty scoped path")
		}
		if err := kpreceipt.ValidateRepoRelativeLocationPath(rel); err != nil {
			return fmt.Errorf("kp-privacy: scoped path %q: %w", rel, err)
		}
		if filepath.IsAbs(rel) {
			return fmt.Errorf("kp-privacy: scoped path must be repo-relative")
		}
		abs := filepath.Clean(filepath.Join(repoRoot, filepath.FromSlash(rel)))
		relCheck, err := filepath.Rel(repoRoot, abs)
		if err != nil {
			return err
		}
		if relCheck == ".." || strings.HasPrefix(relCheck, ".."+string(filepath.Separator)) {
			return fmt.Errorf("kp-privacy: scoped path %q escapes repo root", rel)
		}
	}
	return nil
}

// filesystemTargetDirs maps scoped repo-relative paths to unique absolute directories for Boar targets.
func filesystemTargetDirs(repoRoot string, relPaths []string) ([]string, error) {
	if err := validateScopedPaths(repoRoot, relPaths); err != nil {
		return nil, err
	}
	repoRoot, err := filepath.Abs(repoRoot)
	if err != nil {
		return nil, err
	}
	seen := make(map[string]struct{})
	var dirs []string
	for _, rel := range relPaths {
		abs := filepath.Clean(filepath.Join(repoRoot, filepath.FromSlash(rel)))
		dir := abs
		if !strings.HasSuffix(filepath.ToSlash(rel), "/") {
			if ext := filepath.Ext(abs); ext != "" {
				dir = filepath.Dir(abs)
			}
		}
		dir = filepath.Clean(dir)
		if _, ok := seen[dir]; ok {
			continue
		}
		seen[dir] = struct{}{}
		dirs = append(dirs, dir)
	}
	sort.Strings(dirs)
	return dirs, nil
}
