package kpprivacy

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"unicode"
)

const syntheticManifestName = ".kp-synthetic-data"

const (
	maxSyntheticGlobs     = 64
	maxSyntheticGlobBytes = 256
)

var allowedSyntheticSegments = map[string]bool{
	"testdata": true,
	"fixtures": true,
	"seeds":    true,
}

var forbiddenSyntheticPathChars = "*?[]{}\\"

func loadSyntheticGlobs(repoRoot string) ([]string, error) {
	data, err := os.ReadFile(filepath.Join(repoRoot, syntheticManifestName)) //#nosec G304 -- operator-supplied CLI path or KP-derived path; not from untrusted input
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil, nil
		}
		return nil, err
	}
	return parseSyntheticManifest(data)
}

func parseSyntheticManifest(data []byte) ([]string, error) {
	var raw []string
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, fmt.Errorf("kp-privacy: %s: %w", syntheticManifestName, err)
	}
	paths, err := validateSyntheticGlobs(raw)
	if err != nil {
		return nil, fmt.Errorf("kp-privacy: %s: %w", syntheticManifestName, err)
	}
	return paths, nil
}

func validateSyntheticGlobs(globs []string) ([]string, error) {
	if len(globs) > maxSyntheticGlobs {
		return nil, fmt.Errorf("at most %d globs allowed, got %d", maxSyntheticGlobs, len(globs))
	}
	seen := make(map[string]bool, len(globs))
	out := make([]string, 0, len(globs))
	for i, g := range globs {
		norm, err := normalizeSyntheticManifestPath(g)
		if err != nil {
			return nil, fmt.Errorf("glob[%d]: %w", i, err)
		}
		if len(norm) > maxSyntheticGlobBytes {
			return nil, fmt.Errorf("glob[%d]: exceeds %d bytes", i, maxSyntheticGlobBytes)
		}
		if seen[norm] {
			return nil, fmt.Errorf("glob[%d]: duplicate path %q", i, norm)
		}
		seen[norm] = true
		out = append(out, norm)
	}
	return out, nil
}

func normalizeSyntheticManifestPath(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", fmt.Errorf("empty entry")
	}
	if strings.IndexFunc(raw, unicode.IsSpace) >= 0 {
		return "", fmt.Errorf("must not contain whitespace")
	}
	if strings.ContainsAny(raw, forbiddenSyntheticPathChars) {
		return "", fmt.Errorf("wildcards and glob metacharacters are not allowed")
	}
	raw = strings.ReplaceAll(raw, "\\", "/")
	for _, seg := range strings.Split(raw, "/") {
		if seg == ".." {
			return "", fmt.Errorf("must not contain ..")
		}
	}
	g := path.Clean(raw)
	if g == "." || strings.HasPrefix(g, "/") {
		return "", fmt.Errorf("must be a repo-relative slash path")
	}
	if !globHasAllowedSegment(g) {
		return "", fmt.Errorf("must include a testdata, fixtures, or seeds path segment")
	}
	return g, nil
}

func globHasAllowedSegment(glob string) bool {
	for _, seg := range strings.Split(glob, "/") {
		if allowedSyntheticSegments[seg] {
			return true
		}
	}
	return false
}

func pathMatchesSyntheticGlobs(repoRel string, globs []string) bool {
	if len(globs) == 0 {
		return false
	}
	repoRel = normalizeSyntheticMatchPath(repoRel)
	for _, g := range globs {
		if g == repoRel {
			return true
		}
	}
	return false
}

func normalizeSyntheticMatchPath(repoRel string) string {
	repoRel = strings.TrimSpace(repoRel)
	repoRel = strings.ReplaceAll(repoRel, "\\", "/")
	repoRel = strings.TrimPrefix(repoRel, "./")
	return path.Clean(repoRel)
}
