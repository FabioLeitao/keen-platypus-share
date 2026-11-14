package kpgit

import (
	"strings"
	"testing"
)

func TestPathExistsAtRef_hostilePathIsOneArgument(t *testing.T) {
	sha := strings.Repeat("a", 40)
	paths := []struct {
		name string
		path string
	}{
		{"space", "dir/my file.txt"},
		{"colon", "dir/name:with:colon.txt"},
		{"leading-hyphen", "-leading-hyphen"},
		{"newline", "dir/line\nbreak.txt"},
	}
	for _, tc := range paths {
		p := tc.path
		t.Run(tc.name, func(t *testing.T) {
			var got []string
			testRunGit = func(repoRoot string, args ...string) ([]byte, error) {
				if repoRoot != "/repo" {
					t.Fatalf("repo %q", repoRoot)
				}
				got = append([]string{}, args...)
				return nil, nil
			}
			t.Cleanup(func() { testRunGit = nil })
			ok, err := PathExistsAtRef("/repo", sha, p)
			if err != nil {
				t.Fatal(err)
			}
			if !ok {
				t.Fatal("stubbed git returned success")
			}
			if len(got) < 4 {
				t.Fatalf("args %q", got)
			}
			if got[0] != "cat-file" || got[1] != "-e" || got[2] != "--end-of-options" {
				t.Fatalf("args %q", got)
			}
			spec := sha + ":" + p
			if got[3] != spec {
				t.Fatalf("spec %q want %q", got[3], spec)
			}
			if len(got) != 4 {
				t.Fatalf("extra args %q", got)
			}
			for _, a := range got[:3] {
				if a == p || strings.Contains(a, "\n") {
					t.Fatalf("path leaked into flag %q", a)
				}
			}
		})
	}
}
