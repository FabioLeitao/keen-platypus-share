package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestConfirmEscalateHandsDastToStriker(t *testing.T) {
	dir := t.TempDir()
	logPath := filepath.Join(dir, "argv.txt")
	copyPath := filepath.Join(dir, "ammo-copy.txt")
	stub := filepath.Join(dir, "striker")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + shellQuote(logPath) + "\ncp \"$3\" " + shellQuote(copyPath) + "\n"
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_STRIKER_BIN", stub)
	cve := filepath.Join(dir, "cve.txt")
	vuln := filepath.Join(dir, "vuln.txt")
	if err := os.WriteFile(cve, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(vuln, []byte("banner CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	code := run([]string{
		"--cve", cve,
		"--vuln", vuln,
		"--evidence", "go/kp-stage4/testdata/cve.txt",
		"--schema", schema,
		"--confirm-escalate",
		"--target", "127.0.0.1",
	})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	argv, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(argv)), "\n")
	if len(lines) != 3 || lines[0] != "127.0.0.1" || lines[1] != "--dast" {
		t.Fatalf("argv %q", argv)
	}
	ammo, err := os.ReadFile(copyPath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(lines[2]); !os.IsNotExist(err) {
		t.Fatalf("ammo still present at %s: %v", lines[2], err)
	}
	text := string(ammo)
	if !strings.Contains(text, "CVE-2024-6387") || !strings.Contains(text, "stage4.cve-in-scan") {
		t.Fatalf("ammo missing grounded context: %s", text)
	}
}

func TestAmmoRemovedAfterStrikerHandoff(t *testing.T) {
	dir := t.TempDir()
	logPath := filepath.Join(dir, "argv.txt")
	stub := filepath.Join(dir, "striker")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > " + shellQuote(logPath) + "\nexit 7\n"
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_STRIKER_BIN", stub)
	cve := filepath.Join(dir, "cve.txt")
	vuln := filepath.Join(dir, "vuln.txt")
	if err := os.WriteFile(cve, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(vuln, []byte("banner CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	code := run([]string{
		"--cve", cve,
		"--vuln", vuln,
		"--evidence", "go/kp-stage4/testdata/cve.txt",
		"--schema", schema,
		"--confirm-escalate",
		"--target", "127.0.0.1",
	})
	if code != 7 {
		t.Fatalf("exit %d", code)
	}
	argv, err := os.ReadFile(logPath)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(argv)), "\n")
	if len(lines) != 3 || lines[1] != "--dast" {
		t.Fatalf("argv %q", argv)
	}
	if _, err := os.Stat(lines[2]); !os.IsNotExist(err) {
		t.Fatalf("ammo still present at %s: %v", lines[2], err)
	}
}

func TestNoHandoffWithoutConfirm(t *testing.T) {
	dir := t.TempDir()
	logPath := filepath.Join(dir, "argv.txt")
	stub := filepath.Join(dir, "striker")
	script := "#!/bin/sh\necho ran > " + shellQuote(logPath) + "\nexit 9\n"
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_STRIKER_BIN", stub)
	cve := filepath.Join(dir, "cve.txt")
	vuln := filepath.Join(dir, "vuln.txt")
	if err := os.WriteFile(cve, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(vuln, []byte("banner CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	code := run([]string{
		"--cve", cve,
		"--vuln", vuln,
		"--evidence", "go/kp-stage4/testdata/cve.txt",
		"--schema", schema,
	})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	if _, err := os.Stat(logPath); !os.IsNotExist(err) {
		t.Fatal("kp-striker ran without --confirm-escalate")
	}
}

func TestConfirmWithoutGroundedDoesNotExec(t *testing.T) {
	dir := t.TempDir()
	logPath := filepath.Join(dir, "argv.txt")
	stub := filepath.Join(dir, "striker")
	script := "#!/bin/sh\necho ran > " + shellQuote(logPath) + "\n"
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KP_STRIKER_BIN", stub)
	cve := filepath.Join(dir, "cve.txt")
	if err := os.WriteFile(cve, []byte("nginx returned zero\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	code := run([]string{
		"--cve", cve,
		"--evidence", "go/kp-stage4/testdata/cve.txt",
		"--schema", schema,
		"--confirm-escalate",
		"--target", "127.0.0.1",
	})
	if code != 2 {
		t.Fatalf("exit %d", code)
	}
	if _, err := os.Stat(logPath); !os.IsNotExist(err) {
		t.Fatal("kp-striker ran without a grounded CVE")
	}
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'"
}

// #457: KP_STRIKER_BIN relativo ou não executável é recusado com 2, sem executar nada.
func TestStrikerBinFromEnvMustBeAbsoluteExecutable(t *testing.T) {
	schema, err := filepath.Abs(filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json"))
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	logPath := filepath.Join(dir, "ran")
	script := []byte("#!/bin/sh\necho ran > " + shellQuote(logPath) + "\n")
	for path, mode := range map[string]os.FileMode{
		"bin/striker":     0o755,
		"striker":         0o755,
		"plain":           0o644,
		"path/kp-striker": 0o755,
	} {
		full := filepath.Join(dir, path)
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, script, mode); err != nil {
			t.Fatal(err)
		}
	}
	scan := filepath.Join(dir, "scan.txt")
	if err := os.WriteFile(scan, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	tmp := filepath.Join(dir, "tmp")
	if err := os.Mkdir(tmp, 0o755); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	t.Setenv("TMPDIR", tmp)
	t.Setenv("PATH", filepath.Join(dir, "path"))
	for _, tc := range []struct {
		name, bin string
		code      int
		ran       bool
	}{
		{"relative with slash", "bin/striker", 2, false},
		{"relative dot", "./striker", 2, false},
		{"bare name", "kp-striker", 2, false},
		{"not executable", filepath.Join(dir, "plain"), 2, false},
		{"missing", filepath.Join(dir, "none"), 2, false},
		{"directory", filepath.Join(dir, "bin"), 2, false},
		{"absolute executable", filepath.Join(dir, "striker"), 0, true},
		{"unset uses PATH", "", 0, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			_ = os.Remove(logPath)
			t.Setenv("KP_STRIKER_BIN", tc.bin)
			var code int
			stderr := captureStderr(t, func() {
				code = run([]string{
					"--cve", scan, "--vuln", scan, "--schema", schema,
					"--evidence", "go/kp-stage4/testdata/cve.txt",
					"--confirm-escalate", "--target", "127.0.0.1",
				})
			})
			_, statErr := os.Stat(logPath)
			if code != tc.code || (statErr == nil) != tc.ran {
				t.Fatalf("exit %d, ran %v; want %d, %v (stderr %q)", code, statErr == nil, tc.code, tc.ran, stderr)
			}
			if !tc.ran && !strings.Contains(stderr, "KP_STRIKER_BIN") {
				t.Fatalf("stderr does not name the variable: %q", stderr)
			}
			if left, _ := filepath.Glob(filepath.Join(tmp, "kp-stage4-dast-*")); len(left) != 0 {
				t.Fatalf("ammo left behind: %v", left)
			}
		})
	}
}

func captureStderr(t *testing.T, fn func()) string {
	t.Helper()
	f, err := os.CreateTemp(t.TempDir(), "stderr")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	old := os.Stderr
	os.Stderr = f
	defer func() { os.Stderr = old }()
	fn()
	b, err := os.ReadFile(f.Name())
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}
