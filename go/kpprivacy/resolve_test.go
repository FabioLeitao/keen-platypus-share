package kpprivacy

import (
	"os"
	"path/filepath"
	"testing"
)

func TestResolverPrefersEnvOverride(t *testing.T) {
	dir := t.TempDir()
	envBin := filepath.Join(dir, "from-env")
	if err := os.WriteFile(envBin, []byte{0}, 0o755); err != nil {
		t.Fatal(err)
	}
	pathBin := filepath.Join(dir, "from-path")
	if err := os.WriteFile(pathBin, []byte{0}, 0o755); err != nil {
		t.Fatal(err)
	}

	abs, digest, err := Resolver{
		Getenv: func(key string) string {
			if key == EnvDataBoarBin {
				return envBin
			}
			return ""
		},
		LookPath: func(string) (string, error) {
			return pathBin, nil
		},
	}.Resolve()
	if err != nil {
		t.Fatal(err)
	}
	wantAbs, err := filepath.Abs(envBin)
	if err != nil {
		t.Fatal(err)
	}
	if abs != wantAbs {
		t.Fatalf("abs %q want %q", abs, wantAbs)
	}
	if digest == "" {
		t.Fatal("expected digest for resolved binary")
	}
}
