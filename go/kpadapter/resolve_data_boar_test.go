package kpadapter

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLookPathResolver_DataBoarBinOverride(t *testing.T) {
	bin := filepath.Join(t.TempDir(), "data-boar")
	if err := os.WriteFile(bin, []byte("#!/bin/sh\nexit 0\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("DATA_BOAR_BIN", bin)
	resolver := NewLookPathResolver()
	path, digest, err := resolver.Resolve("data-boar")
	if err != nil {
		t.Fatal(err)
	}
	if path != bin {
		t.Fatalf("path %q want %q", path, bin)
	}
	if digest == "" {
		t.Fatal("expected digest for override binary")
	}
}
