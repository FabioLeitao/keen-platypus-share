package kpadapter

import (
	"path/filepath"
	"testing"
)

func TestNormalizeFindingLocationPath_absoluteInRoot(t *testing.T) {
	root := t.TempDir()
	abs := filepath.Join(root, "pkg", "main.go")
	got, ok := normalizeFindingLocationPath(root, abs)
	if !ok {
		t.Fatal("expected ok")
	}
	if got != "pkg/main.go" {
		t.Fatalf("got %q", got)
	}
}

func TestNormalizeFindingLocationPath_dotDotSegment(t *testing.T) {
	root := t.TempDir()
	got, ok := normalizeFindingLocationPath(root, "../outside.go")
	if ok {
		t.Fatalf("expected drop, got %q", got)
	}
}

func TestNormalizeFindingLocationPath_absoluteOutsideRoot(t *testing.T) {
	root := t.TempDir()
	got, ok := normalizeFindingLocationPath(root, "/etc/passwd")
	if ok {
		t.Fatalf("expected drop, got %q", got)
	}
}
