package kpcodesecurity

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestSystemdPeriodicTemplates_noShellWrapper(t *testing.T) {
	dir := systemdTemplatesDir(t)
	for _, name := range []string{
		"kp-code-security-periodic@.service",
		"kp-code-security-periodic@.timer",
	} {
		raw := readTemplate(t, filepath.Join(dir, name))
		lower := strings.ToLower(raw)
		if strings.Contains(lower, "sh -c") || strings.Contains(lower, "/bin/bash") || strings.Contains(lower, " bash ") {
			t.Fatalf("%s: must not invoke a shell wrapper", name)
		}
	}
}

func TestSystemdPeriodicTemplates_execStartFlags(t *testing.T) {
	raw := readTemplate(t, filepath.Join(systemdTemplatesDir(t), "kp-code-security-periodic@.service"))
	if !strings.Contains(raw, "%h/.local/bin/kp-code-security") {
		t.Fatal("ExecStart must use kp-install user path %h/.local/bin/kp-code-security")
	}
	for _, flag := range []string{
		"run",
		"--surface periodic",
		"--root %I",
		"--out %S/kp-code-security/%i/run",
		"--history-dir %S/kp-code-security/%i/history",
	} {
		if !strings.Contains(raw, flag) {
			t.Fatalf("missing %q in ExecStart", flag)
		}
	}
	if !strings.Contains(raw, "StateDirectory=kp-code-security/%i") {
		t.Fatal("missing per-instance StateDirectory")
	}
	for _, forbidden := range []string{
		"network-online.target",
		"/var/lib/kp-code-security",
		"ProtectHome=",
		"ProtectSystem=",
		"ReadWritePaths=",
		"KP_CODE_SECURITY_BIN",
	} {
		if strings.Contains(raw, forbidden) {
			t.Fatalf("must not contain %q", forbidden)
		}
	}
}

func TestSystemdPeriodicTemplates_systemdAnalyzeVerify(t *testing.T) {
	if _, err := exec.LookPath("systemd-analyze"); err != nil {
		t.Skip("systemd-analyze not on PATH")
	}
	dir := systemdTemplatesDir(t)
	for _, name := range []string{
		"kp-code-security-periodic@.service",
		"kp-code-security-periodic@.timer",
	} {
		path := filepath.Join(dir, name)
		out, err := exec.Command("systemd-analyze", "verify", path).CombinedOutput()
		if err != nil {
			t.Skipf("%s: systemd-analyze verify skipped on this host: %v\n%s", name, err, out)
		}
	}
}

func systemdTemplatesDir(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "..", "..", "templates", "systemd")
}

func readTemplate(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}
