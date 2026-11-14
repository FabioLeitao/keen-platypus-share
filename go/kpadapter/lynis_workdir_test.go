package kpadapter

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestLynisRunDropsRepoProfile(t *testing.T) {
	bin := findScanner(t, "lynis", "/usr/sbin/lynis", "KP_REQUIRE_LYNIS")
	repo := t.TempDir()
	hostile := filepath.Join(repo, "custom.prf")
	if err := os.WriteFile(hostile, []byte("skip-test=KP-HOSTILE\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	control := lynisShowProfiles(t, bin, repo)
	if !strings.Contains(control, hostile) {
		t.Fatalf("repo cwd did not list custom.prf:\n%s", control)
	}
	var work string
	adapter := &LynisAdapter{
		Enabled: true,
		Exec: func(_ context.Context, _ string, args []string, dir string) ([]byte, []byte, int, error) {
			if len(args) > 0 && args[0] == "--version" {
				return []byte("3.1.4\n"), nil, 0, nil
			}
			work = dir
			if dir == repo {
				t.Fatal("lynis cwd is the PR root")
			}
			entries, err := os.ReadDir(dir)
			if err != nil {
				t.Fatal(err)
			}
			if len(entries) != 0 {
				t.Fatalf("private cwd is not empty: %v", entries)
			}
			isolated := lynisShowProfiles(t, bin, dir)
			if strings.Contains(isolated, hostile) || strings.Contains(isolated, "custom.prf") || strings.Contains(isolated, repo) {
				t.Fatalf("private cwd listed the PR profile:\n%s", isolated)
			}
			return []byte("hardening_index=50\n"), nil, 0, nil
		},
	}
	res, err := adapter.Run(context.Background(), repo, postureEntry(), bin)
	if err != nil {
		t.Fatal(err)
	}
	if res.Coverage != kpreceipt.CoverageCompleted {
		t.Fatalf("coverage %s", res.Coverage)
	}
	if work == "" {
		t.Fatal("audit was not executed")
	}
	if _, statErr := os.Stat(work); !os.IsNotExist(statErr) {
		t.Fatalf("private cwd still exists: %v", statErr)
	}
}

func lynisShowProfiles(t *testing.T, bin, dir string) string {
	t.Helper()
	cmd := exec.Command(bin, "show", "profiles")
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil && len(out) == 0 {
		t.Fatalf("lynis show profiles in %s: %v", dir, err)
	}
	return string(out)
}
