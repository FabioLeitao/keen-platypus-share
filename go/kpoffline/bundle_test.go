package kpoffline

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestLoad_fixtureOK(t *testing.T) {
	b, err := Load(fixtureBundleDir(t))
	if err != nil {
		t.Fatal(err)
	}
	if b.RulesRoot == "" || b.VulnDB == nil {
		t.Fatal("missing entries")
	}
	ages, err := b.SnapshotAges("2026-09-28T12:00:05Z")
	if err != nil || len(ages) != 2 {
		t.Fatalf("ages %v err %v", ages, err)
	}
}

func TestLoad_digestMismatch(t *testing.T) {
	dir := copyFixture(t)
	manifest := filepath.Join(dir, "rules", "MANIFEST.sha256")
	if err := os.WriteFile(manifest, []byte("tampered\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(dir); err == nil {
		t.Fatal("expected digest mismatch")
	}
}

func TestLoad_pathTraversal(t *testing.T) {
	dir := copyFixture(t)
	meta := filepath.Join(dir, "metadata.json")
	if err := os.WriteFile(meta, []byte(`{
  "bundle_version":"1",
  "created_at":"2026-09-28T12:00:00Z",
  "entries":[{"name":"x","kind":"rules","path":"../metadata.json","sha256":"00","captured_at":"2026-09-28T12:00:00Z"}]
}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(dir); err == nil {
		t.Fatal("expected traversal error")
	}
}

func TestLoad_duplicateNames(t *testing.T) {
	dir := copyFixture(t)
	meta := filepath.Join(dir, "metadata.json")
	if err := os.WriteFile(meta, []byte(`{
  "bundle_version":"1",
  "created_at":"2026-09-28T12:00:00Z",
  "entries":[
    {"name":"dup","kind":"rules","path":"rules/MANIFEST.sha256","sha256":"cae7017a2e491798beaeffca30f12efd3650080187ed73e47377513b2059df0f","captured_at":"2026-09-28T12:00:00Z"},
    {"name":"dup","kind":"vulndb","path":"vulndb/cache-root.txt","sha256":"4f96caca4e25c1c82667cfb7a817f29b07217a9f666bc4e81946837074ee0e0c","captured_at":"2026-09-28T12:00:00Z"}
  ]
}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(dir); err == nil {
		t.Fatal("expected duplicate name error")
	}
}

func TestLoad_symlinkEscape(t *testing.T) {
	dir := copyFixture(t)
	outside := filepath.Join(t.TempDir(), "secret.txt")
	if err := os.WriteFile(outside, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dir, "rules", "escape.yaml")
	if err := os.Symlink(outside, link); err != nil {
		t.Fatal(err)
	}
	want := "508a6942bbfb9b644cb17f92766d2d33a51fb02303f35edd34edfcd73e1771b8"
	meta := filepath.Join(dir, "metadata.json")
	if err := os.WriteFile(meta, []byte(`{
  "bundle_version":"1",
  "created_at":"2026-09-28T12:00:00Z",
  "entries":[{"name":"bad","kind":"rules","path":"rules/escape.yaml","sha256":"`+want+`","captured_at":"2026-09-28T12:00:00Z"}]
}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(dir); err == nil {
		t.Fatal("expected symlink escape error")
	}
}

func fixtureBundleDir(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "testdata", "bundle", "v1")
}

func copyFixture(t *testing.T) string {
	t.Helper()
	src := fixtureBundleDir(t)
	dst := t.TempDir()
	if err := copyTree(src, dst); err != nil {
		t.Fatal(err)
	}
	return dst
}

func copyTree(src, dst string) error {
	return filepath.WalkDir(src, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(src, path)
		if err != nil {
			return err
		}
		target := filepath.Join(dst, rel)
		if d.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		return os.WriteFile(target, data, 0o644)
	})
}
