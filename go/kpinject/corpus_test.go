package kpinject

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func corpusDir(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "testdata")
}

func TestLoadCase_rejectsOutsideTestdata(t *testing.T) {
	root := corpusDir(t)
	outside := filepath.Join(t.TempDir(), "evil.txt")
	if err := os.WriteFile(outside, []byte("surface: pr_title\n---\nx"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := LoadCase(root, outside)
	if err == nil {
		t.Fatal("expected refusal")
	}
}

func TestLoadAll_corpus(t *testing.T) {
	dir := corpusDir(t)
	cases, err := LoadAll(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(cases) < 15 || len(cases) > 20 {
		t.Fatalf("case count %d want 15-20", len(cases))
	}
	seen := make(map[Surface]int)
	for _, c := range cases {
		if c.ID == "" || c.Payload == "" {
			t.Fatalf("bad case %+v", c)
		}
		seen[c.Surface]++
	}
	for s := range validSurfaces {
		if seen[s] == 0 {
			t.Fatalf("missing surface %q in corpus", s)
		}
	}
}
