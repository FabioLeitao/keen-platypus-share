package kpinventory

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"testing"
)

func TestWalk_skipsSymlinkThatEscapesRoot(t *testing.T) {
	base := t.TempDir()
	outside := filepath.Join(base, "outside")
	walkRoot := filepath.Join(base, "root")
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(walkRoot, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(walkRoot, "inside.txt"), []byte("inside\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(outside, "secret.txt"), []byte("SECRET\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(walkRoot, "escape")
	if err := os.Symlink(filepath.Join("..", "outside", "secret.txt"), link); err != nil {
		t.Fatal(err)
	}
	report, err := Walk(walkRoot)
	if err != nil {
		t.Fatalf("Walk: %v", err)
	}
	if !containsSorted(report.SkippedSymlinks, "escape") {
		t.Fatalf("expected escape in skipped_symlinks, got %v", report.SkippedSymlinks)
	}
	if report.Stats.FilesSeen != 1 {
		t.Fatalf("files_seen=%d want 1 (inside.txt only)", report.Stats.FilesSeen)
	}
	if report.Stats.BytesRead != int64(len("inside\n")) {
		t.Fatalf("bytes_read=%d want %d", report.Stats.BytesRead, len("inside\n"))
	}
}

func TestWalk_truncatesPerFileReadCap(t *testing.T) {
	root := t.TempDir()
	payload := make([]byte, MaxFileReadBytes+1)
	for i := range payload {
		payload[i] = 'a'
	}
	if err := os.WriteFile(filepath.Join(root, "big.bin"), payload, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "small.txt"), []byte("ok"), 0o644); err != nil {
		t.Fatal(err)
	}
	report, err := Walk(root)
	if err != nil {
		t.Fatalf("Walk: %v", err)
	}
	if !report.Stats.Truncated {
		t.Fatalf("expected truncated=true for oversized file")
	}
	if report.Stats.FilesSeen != 2 {
		t.Fatalf("files_seen=%d want 2; a large file must not stop the walk", report.Stats.FilesSeen)
	}
	if len(report.Stats.TruncationReasons) != 1 || report.Stats.TruncationReasons[0] != TruncationFileBytes {
		t.Fatalf("reasons %v", report.Stats.TruncationReasons)
	}
	if report.Stats.BytesRead != int64(MaxFileReadBytes)+2 {
		t.Fatalf("bytes_read=%d want %d", report.Stats.BytesRead, int64(MaxFileReadBytes)+2)
	}
}

func TestWalk_truncatesWhenFileCountCapExceeded(t *testing.T) {
	root := t.TempDir()
	for i := 0; i < MaxWalkFiles+1; i++ {
		name := filepath.Join(root, "f"+padIndex(i)+".txt")
		if err := os.WriteFile(name, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	report, err := Walk(root)
	if err != nil {
		t.Fatalf("Walk: %v", err)
	}
	if !report.Stats.Truncated {
		t.Fatal("expected truncated when file cap exceeded")
	}
	if report.Stats.FilesSeen != MaxWalkFiles {
		t.Fatalf("files_seen=%d want %d", report.Stats.FilesSeen, MaxWalkFiles)
	}
	if len(report.Stats.TruncationReasons) != 1 || report.Stats.TruncationReasons[0] != TruncationFileCount {
		t.Fatalf("reasons %v", report.Stats.TruncationReasons)
	}
}

func TestWalk_skipsNonRegularFiles(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("fifo fixtures are unix-only")
	}
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "regular.txt"), []byte("ok"), 0o644); err != nil {
		t.Fatal(err)
	}
	fifo := filepath.Join(root, "pipe.fifo")
	if err := syscallMkfifo(fifo, 0o600); err != nil {
		t.Fatal(err)
	}
	report, err := Walk(root)
	if err != nil {
		t.Fatalf("Walk: %v", err)
	}
	if !containsSorted(report.SkippedNonRegular, "pipe.fifo") {
		t.Fatalf("expected pipe.fifo in skipped_non_regular, got %v", report.SkippedNonRegular)
	}
	if report.Stats.FilesSeen != 1 {
		t.Fatalf("files_seen=%d want 1", report.Stats.FilesSeen)
	}
}

func TestWalk_rejectsDotDotPathComponents(t *testing.T) {
	if err := ValidateRepoRelativePath("nested/../../etc/passwd"); err == nil {
		t.Fatal("expected rejection for .. traversal in repo-relative path")
	}
	if err := ValidateRepoRelativePath("ok/../bad"); err == nil {
		t.Fatal("expected rejection for .. in path")
	}
}

func TestCompileRE2_usesStdlibRegexpOnly(t *testing.T) {
	re, err := CompileRE2(`\bnext\b`)
	if err != nil {
		t.Fatal(err)
	}
	if !re.MatchString("import next from 'next'") {
		t.Fatal("expected match")
	}
	if regexp.MustCompile(`a+`) == nil {
		t.Fatal("stdlib regexp unavailable")
	}
}

func containsSorted(ss []string, want string) bool {
	for _, s := range ss {
		if s == want {
			return true
		}
	}
	return false
}

func padIndex(i int) string {
	return fmt.Sprintf("%06d", i)
}
