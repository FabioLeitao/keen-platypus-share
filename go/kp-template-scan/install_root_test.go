package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// hostileCwd é uma pasta com catálogo, lock e kp-redact plantados; o processo entra nela.
func hostileCwd(t *testing.T) string {
	t.Helper()
	tmpl, err := os.ReadFile(filepath.Join("..", "..", "templates", "kp-template-scan", "kp-pinned-placeholder.yaml"))
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	for rel, body := range map[string]string{
		"go/kp-redact/go.mod":                   "module x\n",
		"go/kp-template-scan/nuclei.lock.json":  "{}",
		"bin/kp-redact":                         "#!/bin/sh\ncat\n",
		"templates/kp-template-scan/plant.yaml": string(tmpl),
	} {
		path := filepath.Join(root, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(body), 0o755); err != nil { //#nosec G306 -- fake executable in a test dir
			t.Fatal(err)
		}
	}
	t.Chdir(root)
	t.Setenv("PATH", t.TempDir())
	t.Setenv("KP_TEMPLATE_SCAN_TEMPLATES", "")
	t.Setenv("KP_TEMPLATE_SCAN_NUCLEI_BIN", filepath.Join(root, "bin", "kp-redact"))
	return root
}

// #457: chamado pelo nome, fora do PATH, nada do diretório corrente (catálogo, kp-redact ou
// nuclei.lock.json) é aceito, nem com o catálogo dado por flag.
func TestBareArgv0RefusesCwdInstall(t *testing.T) {
	root := hostileCwd(t)
	for _, args := range [][]string{
		{"127.0.0.1"},
		{"127.0.0.1", "--templates", filepath.Join(root, "templates", "kp-template-scan")},
	} {
		var out, errOut bytes.Buffer
		code := runTemplateScan(args, "kp-template-scan", &out, &errOut)
		if code != 1 || !strings.Contains(errOut.String(), "raiz de instalação") {
			t.Errorf("args %q: exit %d stderr %q", args, code, errOut.String())
		}
	}
}

// argv0 com caminho continua achando a própria raiz: chega até o pin do nuclei.
func TestArgv0WithPathReachesNucleiPin(t *testing.T) {
	root := hostileCwd(t)
	var out, errOut bytes.Buffer
	argv0 := filepath.Join(root, "go", "kp-template-scan", "kp-template-scan")
	code := runTemplateScan([]string{"127.0.0.1"}, argv0, &out, &errOut)
	if code != 1 || !strings.Contains(errOut.String(), "nuclei.lock sem sha256") {
		t.Fatalf("exit %d stderr %q", code, errOut.String())
	}
}

// #457: KP_TEMPLATE_SCAN_NUCLEI_BIN é ausente ou o caminho absoluto de um executável.
func TestNucleiBinFromEnvMustBeAbsoluteExecutable(t *testing.T) {
	root := hostileCwd(t)
	t.Setenv("KP_TEMPLATE_SCAN_SKIP_BIN_PIN", "1")
	nmap := filepath.Join(root, "nmap.txt")
	if err := os.WriteFile(nmap, []byte("1/tcp open http\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	argv0 := filepath.Join(root, "go", "kp-template-scan", "kp-template-scan")
	for _, tc := range []struct {
		bin  string
		code int
		msg  string
	}{
		{"bin/kp-redact", 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{"./bin/kp-redact", 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{"nuclei", 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{nmap, 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{filepath.Join(root, "missing"), 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{filepath.Join(root, "bin"), 2, "KP_TEMPLATE_SCAN_NUCLEI_BIN"},
		{filepath.Join(root, "bin", "kp-redact"), 0, "alvo validado"},
		{"  ", 1, "nuclei não encontrado no PATH"},
	} {
		t.Setenv("KP_TEMPLATE_SCAN_NUCLEI_BIN", tc.bin)
		var out, errOut bytes.Buffer
		code := runTemplateScan([]string{"127.0.0.1", "--nmap-output", nmap}, argv0, &out, &errOut)
		if code != tc.code || !strings.Contains(errOut.String(), tc.msg) {
			t.Errorf("bin %q: exit %d stderr %q; want %d with %q", tc.bin, code, errOut.String(), tc.code, tc.msg)
		}
	}
}
