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
