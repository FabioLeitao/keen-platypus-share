package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeInstall cria uma raiz com go/kp-redact/go.mod e bin/kp-redact falso, mais uma saída de
// nmap com uma porta fechada, para o scan não depender da rede.
func writeInstall(t *testing.T) (root, nmap string) {
	t.Helper()
	root = t.TempDir()
	nmap = filepath.Join(root, "nmap.txt")
	for path, body := range map[string]string{
		filepath.Join(root, "go", "kp-redact", "go.mod"): "module x\n",
		filepath.Join(root, "bin", "kp-redact"):          "#!/bin/sh\ncat\n",
		nmap:                                             "1/tcp open http\n",
	} {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(body), 0o755); err != nil { //#nosec G306 -- fake executable in a test dir
			t.Fatal(err)
		}
	}
	return root, nmap
}

// #457: chamado pelo nome, fora do PATH, o kp-redact do diretório corrente não é usado.
func TestBareArgv0DoesNotUseCwdRedact(t *testing.T) {
	root, nmap := writeInstall(t)
	t.Chdir(root)
	t.Setenv("PATH", t.TempDir())
	var out, errOut bytes.Buffer
	code := runVulnScan([]string{"127.0.0.1", "--nmap-output", nmap}, "kp-vuln-scan", &out, &errOut)
	if code != 1 || out.Len() != 0 || !strings.Contains(errOut.String(), "kp-redact ausente") {
		t.Fatalf("exit %d stdout %q stderr %q", code, out.String(), errOut.String())
	}
}

// ADR-0009, emenda de 2026-10-09: o estágio 2 é azul (#452).
func TestBannerIsBlueTeam(t *testing.T) {
	root, nmap := writeInstall(t)
	t.Setenv("PATH", t.TempDir())
	var out, errOut bytes.Buffer
	argv0 := filepath.Join(root, "go", "kp-vuln-scan", "kp-vuln-scan")
	code := runVulnScan([]string{"127.0.0.1", "--nmap-output", nmap}, argv0, &out, &errOut)
	if code != 0 {
		t.Fatalf("exit %d stderr %q", code, errOut.String())
	}
	if !strings.HasPrefix(out.String(), "=== kp-vuln-scan (blue-team): 127.0.0.1 ===\n") {
		t.Fatalf("banner: %q", out.String())
	}
}
