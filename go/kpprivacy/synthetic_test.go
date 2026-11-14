package kpprivacy

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLoadSyntheticGlobs_missingFileIsNil(t *testing.T) {
	dir := t.TempDir()
	globs, err := loadSyntheticGlobs(dir)
	if err != nil {
		t.Fatal(err)
	}
	if globs != nil {
		t.Fatalf("globs %v want nil", globs)
	}
}

func TestLoadSyntheticGlobs_malformedJSON(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, syntheticManifestName), []byte("{not-json"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := loadSyntheticGlobs(dir)
	if err == nil {
		t.Fatal("expected error")
	}
	if !strings.Contains(err.Error(), syntheticManifestName) {
		t.Fatalf("err %q should name manifest", err)
	}
}

func TestValidateSyntheticGlobs_rejectsWildcard(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"testdata/*.csv"})
	if err == nil || !strings.Contains(err.Error(), "wildcards") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsDoubleStar(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"fixtures/**"})
	if err == nil || !strings.Contains(err.Error(), "wildcards") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsWithoutAllowedSegment(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"data/customers.csv"})
	if err == nil || !strings.Contains(err.Error(), "testdata") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsDotDot(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"testdata/../secrets.csv"})
	if err == nil || !strings.Contains(err.Error(), "..") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsLeadingSlash(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"/testdata/a.csv"})
	if err == nil || !strings.Contains(err.Error(), "repo-relative") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsEmptyEntry(t *testing.T) {
	_, err := validateSyntheticGlobs([]string{"testdata/a.csv", "  "})
	if err == nil || !strings.Contains(err.Error(), "empty") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsTooMany(t *testing.T) {
	globs := make([]string, maxSyntheticGlobs+1)
	for i := range globs {
		globs[i] = "testdata/file" + string(rune('a'+i%26)) + ".csv"
	}
	_, err := validateSyntheticGlobs(globs)
	if err == nil || !strings.Contains(err.Error(), "at most") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_rejectsOversizeGlob(t *testing.T) {
	long := "testdata/" + strings.Repeat("x", maxSyntheticGlobBytes)
	_, err := validateSyntheticGlobs([]string{long})
	if err == nil || !strings.Contains(err.Error(), "bytes") {
		t.Fatalf("err %v", err)
	}
}

func TestValidateSyntheticGlobs_acceptsFixturesAndSeeds(t *testing.T) {
	for _, g := range []string{"fixtures/synthetic/a.csv", "seeds/demo.json"} {
		if _, err := validateSyntheticGlobs([]string{g}); err != nil {
			t.Fatalf("glob %q: %v", g, err)
		}
	}
}

func TestPathMatchesSyntheticGlobs(t *testing.T) {
	globs := []string{"testdata/kp235_probe.csv", "fixtures/synthetic/a.csv"}
	cases := []struct {
		path string
		want bool
	}{
		{"testdata/kp235_probe.csv", true},
		{"testdata/other/x.csv", false},
		{"other/foo.csv", false},
		{"fixtures/synthetic/a.csv", true},
	}
	for _, tc := range cases {
		if got := pathMatchesSyntheticGlobs(tc.path, globs); got != tc.want {
			t.Fatalf("path %q got %v want %v", tc.path, got, tc.want)
		}
	}
}
