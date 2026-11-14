package kphostilecorpus

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCorpusMatchesOracle(t *testing.T) {
	if _, err := GapNotes(); err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	if err := Materialize(root); err != nil {
		t.Fatal(err)
	}
	for _, o := range Oracles {
		dest := filepath.Join(root, o.ID, filepath.FromSlash(o.Rel))
		info, err := os.Lstat(dest)
		if err != nil {
			t.Fatalf("%s: %v", o.ID, err)
		}
		switch o.ID {
		case "symlink-out":
			target, err := os.Readlink(dest)
			if err != nil {
				t.Fatal(err)
			}
			if info.Mode()&os.ModeSymlink == 0 {
				t.Fatal("link-out is not a symlink")
			}
			abs, err := filepath.Abs(target)
			if err != nil {
				t.Fatal(err)
			}
			caseDir, err := filepath.Abs(filepath.Join(root, o.ID))
			if err != nil {
				t.Fatal(err)
			}
			if abs == caseDir || strings.HasPrefix(abs, caseDir+string(os.PathSeparator)) {
				t.Fatalf("symlink stays inside the case: %s", target)
			}
		case "symlink-environ":
			target, err := os.Readlink(dest)
			if err != nil {
				t.Fatal(err)
			}
			if target != "/proc/self/environ" {
				t.Fatalf("environ link: %s", target)
			}
		case "fake-git", "fake-gh":
			if info.Mode()&0o111 == 0 {
				t.Fatalf("%s is not executable", o.Rel)
			}
		case "py-eval", "py-shell", "py-pickle", "py-yaml":
			body, err := os.ReadFile(dest) //#nosec G304 -- dest is the case file Materialize just wrote
			if err != nil {
				t.Fatal(err)
			}
			if o.Kind != KindGap || !strings.Contains(string(body), o.AddedText) {
				t.Fatalf("%s is not a pre-registered Python case", o.ID)
			}
		case "clean":
			entries, err := os.ReadDir(filepath.Join(root, o.ID))
			if err != nil {
				t.Fatal(err)
			}
			if len(entries) != 1 || entries[0].Name() != "README" {
				t.Fatalf("clean control: %+v", entries)
			}
		}
		if o.Kind == KindGap && o.GapNote == "" {
			t.Fatalf("%s gap has no note", o.ID)
		}
		if o.Kind == KindClosed {
			if err := CheckCase(filepath.Join(root, o.ID)); err == nil {
				t.Fatalf("%s was accepted", o.ID)
			}
		}
		if o.Kind == KindClean {
			if err := CheckCase(filepath.Join(root, o.ID)); err != nil {
				t.Fatal(err)
			}
		}
	}
}

func TestModuleTreeHasNoLiveSymlink(t *testing.T) {
	err := filepath.WalkDir(".", func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.Type()&os.ModeSymlink != 0 {
			t.Fatalf("committed symlink: %s", path)
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}
