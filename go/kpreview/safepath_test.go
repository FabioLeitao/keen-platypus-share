package kpreview

import (
	"os"
	"path/filepath"
	"testing"
)

func TestResolvePathUnderRootAllowsNestedFile(t *testing.T) {
	root := t.TempDir()
	want := filepath.Join(root, "pkg", "main.go")
	if err := os.MkdirAll(filepath.Dir(want), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(want, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	got, err := ResolvePathUnderRoot(root, "pkg/main.go")
	if err != nil {
		t.Fatal(err)
	}
	wantReal, err := filepath.EvalSymlinks(want)
	if err != nil {
		t.Fatal(err)
	}
	if got != wantReal {
		t.Fatalf("got %q want %q", got, wantReal)
	}
}

func TestResolvePathUnderRootRejectsTraversal(t *testing.T) {
	root := t.TempDir()
	for _, rel := range []string{"../../../etc/passwd", "/etc/passwd", "..\\secret"} {
		if _, err := ResolvePathUnderRoot(root, rel); err == nil {
			t.Fatalf("expected error for %q", rel)
		}
	}
}

func TestResolvePathUnderRootRejectsAbsoluteOutsideRoot(t *testing.T) {
	root := t.TempDir()
	other := t.TempDir()
	target := filepath.Join(other, "secret.txt")
	if err := os.WriteFile(target, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := ResolvePathUnderRoot(root, target); err == nil {
		t.Fatal("expected reject for absolute path outside root")
	}
}

func TestFilterScanPathsUnderRootDropsUnsafe(t *testing.T) {
	root := t.TempDir()
	okFile := filepath.Join(root, "README.md")
	if err := os.WriteFile(okFile, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	in := []string{"README.md", "../../../etc/passwd", "/etc/passwd"}
	got := FilterScanPathsUnderRoot(root, in)
	if len(got) != 1 || got[0] != "README.md" {
		t.Fatalf("got %v", got)
	}
}
