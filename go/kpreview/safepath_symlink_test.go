package kpreview

import (
	"os"
	"path/filepath"
	"testing"
)

func TestResolvePathUnderRootOpenIgnoresSwappedSymlink(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "checkout")
	outside := filepath.Join(base, "outside")
	if err := os.MkdirAll(filepath.Join(root, "real"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	inside := filepath.Join(root, "real", "a.txt")
	secret := filepath.Join(outside, "secret.txt")
	if err := os.WriteFile(inside, []byte("safe"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(secret, []byte("secret"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(root, "link")
	if err := os.Symlink(inside, link); err != nil {
		t.Skipf("symlinks not available: %v", err)
	}
	got, err := ResolvePathUnderRoot(root, "link")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(link); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(secret, link); err != nil {
		t.Fatal(err)
	}
	body, err := os.ReadFile(got) //#nosec G304 -- got is the path ResolvePathUnderRoot just returned
	if err != nil {
		t.Fatal(err)
	}
	if string(body) != "safe" {
		t.Fatalf("open followed the swapped symlink: %q", body)
	}
}

func TestResolvePathUnderRootFollowsSymlinks(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "checkout")
	outside := filepath.Join(base, "outside")
	for _, d := range []string{filepath.Join(root, "real"), outside} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	for _, f := range []string{filepath.Join(root, "real", "a.txt"), filepath.Join(outside, "secret.txt")} {
		if err := os.WriteFile(f, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	links := map[string]string{
		"escape-file": filepath.Join(outside, "secret.txt"),
		"escape-dir":  outside,
		"inside":      filepath.Join(root, "real"),
		"dangling":    filepath.Join(base, "does-not-exist"),
		"loop-a":      filepath.Join(root, "loop-b"),
		"loop-b":      filepath.Join(root, "loop-a"),
	}
	for name, target := range links {
		if err := os.Symlink(target, filepath.Join(root, name)); err != nil {
			t.Skipf("symlinks not available: %v", err)
		}
	}
	refused := []string{"escape-file", "escape-dir", "escape-dir/secret.txt", "escape-dir/new-file.txt", "dangling", "loop-a"}
	for _, rel := range refused {
		if _, err := ResolvePathUnderRoot(root, rel); err == nil {
			t.Fatalf("%q must be refused: it resolves outside the checkout (or cannot be resolved)", rel)
		}
	}
	allowed := []string{"real/a.txt", "inside/a.txt", "inside", "real/not-yet-there.txt", "brand-new/dir/file.txt"}
	for _, rel := range allowed {
		if _, err := ResolvePathUnderRoot(root, rel); err != nil {
			t.Fatalf("%q must be allowed: %v", rel, err)
		}
	}
	// the root itself reached through a symlink is the same checkout
	viaLink := filepath.Join(base, "root-link")
	if err := os.Symlink(root, viaLink); err == nil {
		if _, err := ResolvePathUnderRoot(viaLink, "real/a.txt"); err != nil {
			t.Fatalf("a root given through a symlink must work: %v", err)
		}
		if _, err := ResolvePathUnderRoot(viaLink, "escape-file"); err == nil {
			t.Fatal("a symlink escape must be refused when the root is a symlink too")
		}
	}
}
