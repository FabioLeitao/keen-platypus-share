package main

import (
	"bytes"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestBuildNucleiArgvAlwaysNoInteractsh(t *testing.T) {
	argv := buildNucleiArgv("/bin/nuclei", "/tmp/t", "http://127.0.0.1:80", 10, 5, 8, 0, defaultTags, sensitiveTags)
	if !argvHasNoInteractsh(argv) {
		t.Fatalf("missing -no-interactsh: %v", argv)
	}
	joined := strings.Join(argv, " ")
	if strings.Contains(joined, "-update-templates") || argvLooksLikeExfil(argv) {
		t.Fatalf("unsafe argv: %v", argv)
	}
	if !strings.Contains(joined, "-disable-update-check") {
		t.Fatal("missing disable-update-check")
	}
	if !strings.Contains(joined, "-exclude-tags") {
		t.Fatalf("default argv must exclude intrusive tags (#178): %v", argv)
	}
	for _, tag := range []string{"default-login", "intrusive", "fuzz", "dos"} {
		if !strings.Contains(joined, tag) {
			t.Fatalf("missing excluded tag %s in %v", tag, argv)
		}
	}
}

func TestRejectInteractshDisableFlag(t *testing.T) {
	opt := parseScanArgs([]string{"127.0.0.1", "-no-interactsh=false"})
	if opt.usage == "" {
		t.Fatal("expected reject")
	}
}

func TestIntrusiveRequiresDoubleConfirm(t *testing.T) {
	opt := parseScanArgs([]string{"127.0.0.1", "--allow-intrusive-tags"})
	if !opt.allowIntrusive || opt.confirmIntrusive {
		t.Fatalf("%+v", opt)
	}
}

func TestEmptyTemplatesDirFailsCount(t *testing.T) {
	dir := t.TempDir()
	if countTemplateYAML(dir) != 0 {
		t.Fatal("expected 0")
	}
}

func TestPinnedPlaceholderPassesStructuralAllowlist(t *testing.T) {
	path := filepath.Join("..", "..", "templates", "kp-template-scan", "kp-pinned-placeholder.yaml")
	if err := validateTemplateFile(path, ""); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join("..", "..", "templates", "kp-template-scan")
	if err := validateTemplateDir(dir, "127.0.0.1"); err != nil {
		t.Fatal(err)
	}
}

func TestForbiddenCodeConstructRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "evil-code.yaml")
	body := "id: evil\ninfo:\n  name: no\n  severity: info\ncode:\n  - engine: sh\n    source: echo pwn\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	err := validateTemplateFile(path, "")
	if err == nil {
		t.Fatal("expected reject")
	}
	if !strings.Contains(err.Error(), "recusad") {
		t.Fatalf("want recusa, got %v", err)
	}
	if err := validateTemplateDir(dir, ""); err == nil {
		t.Fatal("dir should fail")
	}
}

func TestForbiddenJavascriptConstructRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "evil-js.yaml")
	body := "id: evil-js\ninfo:\n  name: no\njavascript:\n  - code: \"1+1\"\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, ""); err == nil {
		t.Fatal("expected reject")
	}
}

func TestForbiddenPythonTagRejected(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "pickle.yaml")
	body := "id: pickle\ninfo:\n  name: no\nhttp:\n  - method: GET\n    path: [\"{{BaseURL}}/\"]\n    body: !!python/object:os.system \"id\"\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := validateTemplateFile(path, ""); err == nil {
		t.Fatal("expected reject python tag")
	}
}

func TestNucleiLockPinsReleaseV3111(t *testing.T) {
	lock, err := loadNucleiLock("nuclei.lock.json")
	if err != nil {
		t.Fatal(err)
	}
	if lock.Version != "v3.11.1" {
		t.Fatalf("version=%q", lock.Version)
	}
	want := map[string]string{
		"linux/amd64":   "c49588140f357cbdddd5436dec11201953a4c5390faeec90777f9ee2cfd70251",
		"linux/arm64":   "f27098e0be0cc370af52274611608ad61896d7f0a024e35b136327d39e725477",
		"darwin/amd64":  "210c3a197ff53659af7905e2363391664c41755d0569a0ab0566e9884b811ad1",
		"darwin/arm64":  "f427ae885dcd60be25cf27c34a416ef18a803b29e153d5568057d7b6012a454d",
		"windows/amd64": "73d5e5b0dde9ea5d5fc15dcc34c756148ccae20dc431a21e611af11b8649b480",
	}
	for key, sum := range want {
		if lock.SHA256[key] != sum {
			t.Fatalf("%s=%q", key, lock.SHA256[key])
		}
	}
}

func TestPinEmptyLockFails(t *testing.T) {
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "")
	_ = os.Unsetenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN")
	lock := filepath.Join("nuclei.lock.json")
	err := verifyNucleiPin("/bin/true", lock)
	if err == nil {
		t.Fatal("expected pin failure on empty sha256")
	}
}

func TestPinMismatchNamesOfficialRelease(t *testing.T) {
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "")
	_ = os.Unsetenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN")
	err := verifyNucleiPin("/bin/true", "nuclei.lock.json")
	if err == nil {
		t.Fatal("expected mismatch against the release pin")
	}
	msg := err.Error()
	if !strings.Contains(msg, "binário oficial do release") || !strings.Contains(msg, "build local nunca bate") {
		t.Fatal(msg)
	}
}

func TestPinSkipEnv(t *testing.T) {
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "1")
	if err := verifyNucleiPin("/bin/true", "missing.json"); err != nil {
		t.Fatal(err)
	}
}

func captureStderr(t *testing.T, fn func()) string {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	old := os.Stderr
	os.Stderr = w
	fn()
	_ = w.Close()
	os.Stderr = old
	var buf bytes.Buffer
	_, _ = io.Copy(&buf, r)
	_ = r.Close()
	return buf.String()
}

func TestPinSkipPrintsWarning(t *testing.T) {
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "1")
	text := captureStderr(t, func() {
		if err := verifyNucleiPin("/bin/true", "missing.json"); err != nil {
			t.Fatal(err)
		}
	})
	if !strings.Contains(text, "pin do binario nuclei DESLIGADO por KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1") {
		t.Fatalf("missing pin warning: %q", text)
	}
}

func TestPinWithoutSkipDoesNotWarn(t *testing.T) {
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "")
	_ = os.Unsetenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN")
	text := captureStderr(t, func() {
		_ = verifyNucleiPin("/bin/true", "nuclei.lock.json")
	})
	if strings.Contains(text, "DESLIGADO") {
		t.Fatalf("warning without the skip env: %q", text)
	}
}

func TestDNSExfilSummaryCleanQueries(t *testing.T) {
	names := parseDNSQueryNames("example.com\n\nlab.local\n")
	if len(names) != 2 {
		t.Fatalf("names=%v", names)
	}
	lines := formatDNSExfilSummary(names)
	joined := strings.Join(lines, "\n")
	if !strings.Contains(joined, "DNS queries: 2") {
		t.Fatalf("%q", joined)
	}
	if !strings.Contains(joined, "nenhum domínio bateu com needles de exfil") {
		t.Fatalf("%q", joined)
	}
	if strings.Contains(joined, "EXFIL:") {
		t.Fatal(joined)
	}
}

func TestDNSExfilSummaryHitsGithubUpdateCheck(t *testing.T) {
	lines := formatDNSExfilSummary([]string{"cdn.example.com", "github.com"})
	joined := strings.Join(lines, "\n")
	if !strings.Contains(joined, `EXFIL: domínio "github.com" bateu com needle "github.com"`) {
		t.Fatalf("%q", joined)
	}
}

func TestDNSExfilSummaryHitsOASTNeedle(t *testing.T) {
	lines := formatDNSExfilSummary([]string{"cdn.example.com", "abc.oast.pro"})
	joined := strings.Join(lines, "\n")
	if !strings.Contains(joined, "DNS queries: 2") {
		t.Fatalf("%q", joined)
	}
	if !strings.Contains(joined, `EXFIL: domínio "abc.oast.pro" bateu com needle "oast."`) {
		t.Fatalf("%q", joined)
	}
	if strings.Contains(joined, "nenhum domínio") {
		t.Fatal(joined)
	}
}

func TestDeadTsharkIsNotReportedClean(t *testing.T) {
	dir := t.TempDir()
	stub := filepath.Join(dir, "tshark")
	if err := os.WriteFile(stub, []byte("#!/bin/sh\nexit 1\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("KP_TEMPLATE_SCAN_TSHARK_EXFIL", "1")
	t.Setenv("KP_TEMPLATE_SCAN_TSHARK_IFACE", "lo")
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	old := os.Stderr
	os.Stderr = w
	capCmd, pcapPath, captureActive := startExfilCapture()
	stopExfilCapture(capCmd, pcapPath, captureActive, os.Stderr)
	_ = w.Close()
	os.Stderr = old
	var buf bytes.Buffer
	_, _ = io.Copy(&buf, r)
	_ = r.Close()
	text := buf.String()
	if !strings.Contains(text, "captura NAO ativa") {
		t.Fatalf("missing inactive notice: %q", text)
	}
	if strings.Contains(text, "nenhum domínio bateu") {
		t.Fatalf("dead capture reported clean: %q", text)
	}
	assertPcapRemoved(t, pcapPath)
}

// #461: a capture that never became active still created its kp-tpl-exfil-*.pcap.
func assertPcapRemoved(t *testing.T, pcapPath string) {
	t.Helper()
	if pcapPath == "" {
		return
	}
	if _, err := os.Lstat(pcapPath); !os.IsNotExist(err) {
		_ = os.Remove(pcapPath)
		t.Fatalf("stopExfilCapture left %s behind (err=%v)", pcapPath, err)
	}
}

func TestLiveTsharkStaysActive(t *testing.T) {
	dir := t.TempDir()
	stub := filepath.Join(dir, "tshark")
	script := "#!/bin/sh\ntrap 'exit 0' INT TERM\nsleep 3\nexit 0\n"
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("KP_TEMPLATE_SCAN_TSHARK_EXFIL", "1")
	t.Setenv("KP_TEMPLATE_SCAN_TSHARK_IFACE", "lo")
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	old := os.Stderr
	os.Stderr = w
	capCmd, pcapPath, captureActive := startExfilCapture()
	stopExfilCapture(capCmd, pcapPath, captureActive, io.Discard)
	_ = w.Close()
	os.Stderr = old
	var buf bytes.Buffer
	_, _ = io.Copy(&buf, r)
	_ = r.Close()
	text := buf.String()
	if !captureActive {
		t.Fatalf("live capture marked inactive: %q", text)
	}
	if strings.Contains(text, "captura NAO ativa") {
		t.Fatalf("live capture warned inactive: %q", text)
	}
	assertPcapRemoved(t, pcapPath)
}
