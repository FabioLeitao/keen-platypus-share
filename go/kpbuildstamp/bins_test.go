package kpbuildstamp

import (
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

var goBuildLine = regexp.MustCompile(`cd "\$ROOT/([^"]+)" && go build .* -o ([^ ]+) (\./cmd/[^ )]+|\.)`)

func TestEveryGoBinaryPrintsEmbeddedStamp(t *testing.T) {
	root := repoRoot(t)
	script, err := os.ReadFile(filepath.Join(root, "scripts", "build-native-bins.sh"))
	if err != nil {
		t.Fatal(err)
	}
	matches := goBuildLine.FindAllStringSubmatch(string(script), -1)
	if len(matches) < 20 {
		t.Fatalf("parsed %d go build lines, want the native set", len(matches))
	}
	const (
		commit = "abc123def456"
		dirty  = "false"
		want   = "kp-build abc123def456 dirty=false"
	)
	ldflags := "-X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Commit=" + commit +
		" -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Dirty=" + dirty
	for _, m := range matches {
		dir, name, pkg := m[1], m[2], m[3]
		t.Run(name, func(t *testing.T) {
			bin := filepath.Join(t.TempDir(), name)
			cmd := exec.Command("go", "build", "-ldflags", ldflags, "-o", bin, pkg)
			cmd.Dir = filepath.Join(root, dir)
			// -mod=readonly ignores a vendor/ directory, so a replace that
			// points at a sibling checkout fails on a runner that does not
			// have that sibling. A committed vendor is the CI copy.
			mod := "-mod=readonly"
			if _, statErr := os.Stat(filepath.Join(cmd.Dir, "vendor", "modules.txt")); statErr == nil {
				mod = "-mod=vendor"
			}
			cmd.Env = append(os.Environ(), "GOFLAGS="+mod)
			out, err := cmd.CombinedOutput()
			if err != nil {
				t.Fatalf("build: %v\n%s", err, out)
			}
			ver := exec.Command(bin, "--version")
			got, err := ver.Output()
			if err != nil {
				t.Fatalf("--version: %v\n%s", err, got)
			}
			if strings.TrimSpace(string(got)) != want {
				t.Fatalf("stdout %q", got)
			}
			if name == "kp-cve-lookup" {
				prod := exec.Command(bin, "--product", "OpenSSH", "--version", "9.6p1")
				prodOut, _ := prod.CombinedOutput()
				if strings.Contains(string(prodOut), "kp-build ") {
					t.Fatalf("product --version printed the build stamp: %s", prodOut)
				}
			}
		})
	}
}

func repoRoot(t *testing.T) string {
	t.Helper()
	dir, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "scripts", "build-native-bins.sh")); err == nil {
			return dir
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			t.Fatal("repo root not found")
		}
		dir = parent
	}
}
