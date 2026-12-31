//go:build lynxreal

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// #545: contrato com o latent-lynx real (>= 0.1.0), fora do CI, que não tem o binário:
//
//	KP_TEST_LYNX_BIN=/caminho/latent-lynx go test -tags lynxreal -run RealBinary ./...
func TestLogSarifToLynx_545_RealBinary(t *testing.T) {
	bin := os.Getenv("KP_TEST_LYNX_BIN")
	if bin == "" {
		t.Fatal("KP_TEST_LYNX_BIN ausente")
	}
	t.Setenv("LYNX_BIN", bin)
	t.Setenv("KP_LYNX_EMBEDDER", "mock")
	db := filepath.Join(t.TempDir(), "lynx.db")
	if err := logSarifToLynx("run-real", db, "OpenSSH report"); err != nil {
		t.Fatalf("indexar: %v", err)
	}
	out, err := exec.Command(bin, "--db", db, "--embedder", "mock", "--query", "OpenSSH report").Output() //nolint:gosec // binário dado pelo operador
	if err != nil {
		t.Fatalf("consultar: %v", err)
	}
	if !strings.Contains(string(out), "kp-striker/run-real/report.md") {
		t.Fatalf("relatório fora do índice: %s", out)
	}
}
