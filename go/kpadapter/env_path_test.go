package kpadapter

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestScrubbedEnv_PATHDropsRelativeEntries(t *testing.T) {
	if os.Getenv(execTestWantHelper) == "1" {
		dispatchExecTestHelper(os.Getenv(execTestHelperEnv))
		return
	}
	repo := t.TempDir()
	probeName := "kp_adapter_path_probe_bin"
	probePath := filepath.Join(repo, probeName)
	script := "#!/bin/sh\nprintf planted\n"
	if err := os.WriteFile(probePath, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	relDir := filepath.Join(repo, "rel", "dir")
	if err := os.MkdirAll(relDir, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", ".:/usr/bin:/bin::"+relDir)

	_, stderr, code, err := defaultToolExec(
		context.Background(),
		os.Args[0],
		[]string{"-test.run=^" + t.Name() + "$"},
		repo,
		testHelperExtraEnv("path_lookup"),
	)
	if err != nil {
		t.Fatalf("exec err %v stderr %q", err, stderr)
	}
	stderrStr := string(stderr)
	if code == 9 || strings.Contains(stderrStr, "planted") {
		t.Fatalf("relative PATH resolved repo binary: code %d stderr %q", code, stderrStr)
	}
	if code != 0 && code != 8 {
		t.Fatalf("code %d stderr %q", code, stderrStr)
	}
	if strings.Contains(stderrStr, "lookup_ok:") && strings.Contains(stderrStr, repo) {
		t.Fatalf("lookup must not target repo: %q", stderrStr)
	}
}

func TestSanitizePathEnv_absoluteOnly(t *testing.T) {
	got := sanitizePathEnv(".:/usr/bin:/bin::rel/dir")
	if strings.Contains(got, ".") || strings.Contains(got, "rel") {
		t.Fatalf("sanitize %q", got)
	}
	if got != "/usr/bin:/bin" {
		t.Fatalf("got %q", got)
	}
	if sanitizePathEnv("::") != defaultScannerPath {
		t.Fatalf("empty %q", sanitizePathEnv("::"))
	}
}
