package kpinventory

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreview"
)

// WalkStats counts entries visited during a safe read-only walk.
type WalkStats struct {
	FilesSeen         int
	DirsSeen          int
	BytesRead         int64
	Truncated         bool
	TruncationReasons []string
}

// WalkReport is the audit trail for Walk.
type WalkReport struct {
	Stats             WalkStats
	SkippedSymlinks   []string
	SkippedNonRegular []string
	Files             []string
	BoundaryDirs      []string
}

var errWalkStopped = errors.New("walk stopped at cap")

// Walk performs a read-only traversal of root. It never executes project code, follows symlinks,
// or reads more than MaxFileReadBytes per file. Symlinks that escape root are listed in
// SkippedSymlinks (repo-relative paths, sorted).
func Walk(root string) (WalkReport, error) {
	rootAbs, err := filepath.Abs(filepath.Clean(root))
	if err != nil {
		return WalkReport{}, err
	}
	info, err := os.Lstat(rootAbs)
	if err != nil {
		return WalkReport{}, err
	}
	if !info.IsDir() {
		return WalkReport{}, fmt.Errorf("root is not a directory")
	}
	report := WalkReport{}
	if err := walkDir(rootAbs, rootAbs, "", &report); err != nil && !errors.Is(err, errWalkStopped) {
		return report, err
	}
	sort.Strings(report.SkippedSymlinks)
	sort.Strings(report.SkippedNonRegular)
	sort.Strings(report.Files)
	sort.Strings(report.BoundaryDirs)
	return report, nil
}

// ValidateRepoRelativePath enforces repo-relative path rules for emitted inventory paths.
func ValidateRepoRelativePath(rel string) error {
	rel = strings.TrimSpace(rel)
	if rel == "" {
		return fmt.Errorf("empty path")
	}
	if filepath.IsAbs(rel) {
		return fmt.Errorf("absolute path not allowed")
	}
	if strings.HasPrefix(rel, "~") {
		return fmt.Errorf("home-relative path not allowed")
	}
	if strings.Contains(rel, "\\") {
		return fmt.Errorf("backslash not allowed in repo-relative path")
	}
	slash := filepath.ToSlash(rel)
	for _, part := range strings.Split(slash, "/") {
		if part == ".." {
			return fmt.Errorf("path traversal not allowed")
		}
	}
	cleanRel := filepath.Clean(slash)
	if cleanRel == ".." || strings.HasPrefix(cleanRel, "../") {
		return fmt.Errorf("path traversal not allowed")
	}
	return nil
}

func walkDir(rootAbs, dirAbs, rel string, report *WalkReport) error {
	entries, err := os.ReadDir(dirAbs)
	if err != nil {
		return err
	}
	for _, ent := range entries {
		name := ent.Name()
		if name == "." || name == ".." {
			continue
		}
		childRel := name
		if rel != "" {
			childRel = filepath.Join(rel, name)
		}
		childRel = filepath.ToSlash(childRel)
		if err := ValidateRepoRelativePath(childRel); err != nil {
			continue
		}
		childAbs := filepath.Join(dirAbs, name)
		info, err := os.Lstat(childAbs)
		if err != nil {
			return err
		}
		mode := info.Mode()
		if mode&os.ModeSymlink != 0 {
			if symlinkEscapesRoot(rootAbs, childRel) {
				report.SkippedSymlinks = append(report.SkippedSymlinks, childRel)
			}
			continue
		}
		if mode.IsDir() {
			report.Stats.DirsSeen++
			if isPruneDir(name) {
				report.BoundaryDirs = append(report.BoundaryDirs, childRel)
				continue
			}
			if err := walkDir(rootAbs, childAbs, childRel, report); err != nil {
				return err
			}
			continue
		}
		if !mode.IsRegular() {
			report.SkippedNonRegular = append(report.SkippedNonRegular, childRel)
			continue
		}
		if report.Stats.FilesSeen >= MaxWalkFiles {
			report.Stats.markTruncated(TruncationFileCount)
			return errWalkStopped
		}
		n, truncated, err := readRegularCapped(childAbs)
		if err != nil {
			return err
		}
		report.Stats.FilesSeen++
		report.Stats.BytesRead += n
		report.Files = append(report.Files, childRel)
		if truncated {
			report.Stats.markTruncated(TruncationFileBytes)
		}
	}
	return nil
}

func (s *WalkStats) markTruncated(reason string) {
	s.Truncated = true
	for _, existing := range s.TruncationReasons {
		if existing == reason {
			return
		}
	}
	s.TruncationReasons = append(s.TruncationReasons, reason)
	sort.Strings(s.TruncationReasons)
}

func symlinkEscapesRoot(rootAbs, rel string) bool {
	_, err := kpreview.ResolvePathUnderRoot(rootAbs, rel)
	return err != nil
}

func readRegularCapped(path string) (n int64, truncated bool, err error) {
	f, err := os.Open(path) //#nosec G304 -- path from walking the operator-specified scan target; file content handled as untrusted data downstream
	if err != nil {
		return 0, false, err
	}
	defer f.Close()
	limited := io.LimitReader(f, int64(MaxFileReadBytes)+1)
	data, err := io.ReadAll(limited)
	if err != nil {
		return 0, false, err
	}
	if len(data) > MaxFileReadBytes {
		return int64(MaxFileReadBytes), true, nil
	}
	return int64(len(data)), false, nil
}
