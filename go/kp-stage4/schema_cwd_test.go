package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// Three lookups, none of them from the process cwd. The binary is built
// only under t.TempDir. KP_ROOT is unset in the walk case so the search
// starts at the binary and climbs until schemas/kp-finding.v1.schema.json.
// A set KP_ROOT wins over that climb. An explicit --schema wins over both.
func TestRunDefaultSchemaFromRepoWhenCwdIsEmpty(t *testing.T) {
	repoSchema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	body, err := os.ReadFile(repoSchema)
	if err != nil {
		t.Fatal(err)
	}
	tree := t.TempDir()
	if err := os.MkdirAll(filepath.Join(tree, "schemas"), 0o755); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join(tree, "schemas", "kp-finding.v1.schema.json")
	if err := os.WriteFile(schema, body, 0o644); err != nil {
		t.Fatal(err)
	}
	binDir := filepath.Join(tree, "go", "kp-stage4")
	if err := os.MkdirAll(binDir, 0o755); err != nil {
		t.Fatal(err)
	}
	bin := filepath.Join(binDir, "kp-stage4")
	build := exec.Command("go", "build", "-o", bin, ".")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}

	cveHost := t.TempDir()
	cve := filepath.Join(cveHost, "cve.txt")
	if err := os.WriteFile(cve, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	const evidence = "go/kp-stage4/testdata/cve.txt"

	t.Run("walk from the binary", func(t *testing.T) {
		empty := t.TempDir()
		cmd := exec.Command(bin, "--cve", cve, "--evidence", evidence)
		cmd.Dir = empty
		cmd.Env = envWithoutKPRoot()
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("exit: %v\n%s", err, out)
		}
		if !strings.Contains(string(out), "stage4.cve-lookup-only") {
			t.Fatalf("stdout %s", out)
		}
	})

	t.Run("KP_ROOT with the binary outside the tree", func(t *testing.T) {
		outside := t.TempDir()
		binOut := filepath.Join(outside, "kp-stage4")
		raw, err := os.ReadFile(bin)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(binOut, raw, 0o755); err != nil {
			t.Fatal(err)
		}
		empty := t.TempDir()
		cmd := exec.Command(binOut, "--cve", cve, "--evidence", evidence)
		cmd.Dir = empty
		cmd.Env = append(envWithoutKPRoot(), "KP_ROOT="+tree)
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("exit: %v\n%s", err, out)
		}
		if !strings.Contains(string(out), "stage4.cve-lookup-only") {
			t.Fatalf("stdout %s", out)
		}
	})

	t.Run("explicit schema wins", func(t *testing.T) {
		reject := filepath.Join(tree, "reject.schema.json")
		if err := os.WriteFile(reject, []byte(`{"type":"object","additionalProperties":false}`), 0o644); err != nil {
			t.Fatal(err)
		}
		empty := t.TempDir()
		cmd := exec.Command(bin, "--cve", cve, "--evidence", evidence, "--schema", reject)
		cmd.Dir = empty
		cmd.Env = append(envWithoutKPRoot(), "KP_ROOT="+tree)
		out, err := cmd.CombinedOutput()
		if err == nil {
			t.Fatalf("explicit --schema was ignored\n%s", out)
		}
		if strings.Contains(string(out), "stage4.cve-lookup-only") {
			t.Fatalf("finding emitted under the rejecting schema\n%s", out)
		}
		if !strings.Contains(string(out), "does not match") {
			t.Fatalf("stderr %s", out)
		}
	})
}

func envWithoutKPRoot() []string {
	var env []string
	for _, e := range os.Environ() {
		if strings.HasPrefix(e, "KP_ROOT=") {
			continue
		}
		env = append(env, e)
	}
	return env
}
