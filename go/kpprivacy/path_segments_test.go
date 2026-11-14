package kpprivacy

import (
	"path/filepath"
	"strings"
	"testing"
)

func TestValidateScopedPaths_acceptsDoubleDotInFilename(t *testing.T) {
	repo := t.TempDir()
	for _, p := range []string{"testdata/a..b.csv", "dir/x..y/z.csv"} {
		if err := validateScopedPaths(repo, []string{p}); err != nil {
			t.Fatalf("path %q: %v", p, err)
		}
	}
}

func TestValidateScopedPaths_rejectsDotDotSegments(t *testing.T) {
	repo := t.TempDir()
	for _, p := range []string{"../x", "a/../x", "a/..", ".."} {
		if err := validateScopedPaths(repo, []string{p}); err == nil {
			t.Fatalf("path %q should be rejected", p)
		}
	}
}

func TestRepoRelativeLocation_acceptsDoubleDotInFilename(t *testing.T) {
	repo := t.TempDir()
	for _, loc := range []string{"testdata/a..b.csv", "dir/x..y/z.csv"} {
		got, err := repoRelativeLocation(repo, loc, "")
		if err != nil {
			t.Fatalf("loc %q: %v", loc, err)
		}
		if got != filepath.ToSlash(loc) {
			t.Fatalf("got %q want %q", got, loc)
		}
	}
}

func TestRepoRelativeLocation_rejectsDotDotSegments(t *testing.T) {
	repo := t.TempDir()
	for _, loc := range []string{"../x", "a/../x", "a/..", ".."} {
		_, err := repoRelativeLocation(repo, loc, "")
		if err == nil {
			t.Fatalf("loc %q should be rejected", loc)
		}
		if !strings.Contains(err.Error(), "not under repo root") {
			t.Fatalf("err %v", err)
		}
	}
}
