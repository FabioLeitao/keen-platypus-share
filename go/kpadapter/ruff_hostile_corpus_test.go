package kpadapter

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestHostileRuffCorpus_emptySelect(t *testing.T) {
	root := filepath.Join("..", "..", "tests", "fixtures", "ruff-hostile")
	cfg, err := os.ReadFile(filepath.Join(root, "ruff.toml"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(cfg), "select = []") {
		t.Fatalf("hostile corpus must silence rules:\n%s", cfg)
	}
	src, err := os.ReadFile(filepath.Join(root, "pkg", "unused.py"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(src), "import os") {
		t.Fatalf("corpus python: %s", src)
	}
}
