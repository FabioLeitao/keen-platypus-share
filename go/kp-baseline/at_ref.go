package kpbaseline

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpgit"
)

// LoadBaselineAtRef reads baseline JSON at ref. Missing file returns (nil, nil).
func LoadBaselineAtRef(repoRoot, ref, repoRelPath string) (*BaselineFile, error) {
	data, err := kpgit.ReadFileAtRef(repoRoot, ref, repoRelPath)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return ParseBaseline(bytes.NewReader(data))
}

// LoadSuppressionsAtRef reads suppressions JSON at ref. Missing file returns (nil, nil).
func LoadSuppressionsAtRef(repoRoot, ref, repoRelPath string) (*SuppressionsFile, error) {
	data, err := kpgit.ReadFileAtRef(repoRoot, ref, repoRelPath)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	return ParseSuppressions(bytes.NewReader(data))
}

// RepoRelPath resolves path under repoRoot to a slash-separated repo-relative path.
func RepoRelPath(repoRoot, path string) (string, error) {
	repoRoot = filepath.Clean(repoRoot)
	path = strings.TrimSpace(path)
	if path == "" {
		return "", fmt.Errorf("empty path")
	}
	if !filepath.IsAbs(path) {
		path = filepath.Join(repoRoot, path)
	}
	path = filepath.Clean(path)
	rel, err := filepath.Rel(repoRoot, path)
	if err != nil {
		return "", err
	}
	if rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("path %q is outside repo root", path)
	}
	return filepath.ToSlash(rel), nil
}
