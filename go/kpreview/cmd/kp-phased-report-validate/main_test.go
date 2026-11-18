package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// D5.4-14 (docs/desenho/5.4.md): exit 0/1/2 of the validator entry point.

func fixture(t *testing.T, name string) string {
	t.Helper()
	return filepath.Join("..", "..", "testdata", name)
}

func runValidate(args ...string) (int, string, string) {
	var out, errb bytes.Buffer
	rc := run(args, &out, &errb)
	return rc, out.String(), errb.String()
}

func TestValidReportExitsZeroAndPrintsOk(t *testing.T) {
	rc, out, _ := runValidate(fixture(t, "phased_report_skipped_capped.json"))
	if rc != 0 || out != "ok\n" {
		t.Fatalf("rc=%d out=%q", rc, out)
	}
}

func TestBadCodeExitsOneWithOneLine(t *testing.T) {
	b, err := os.ReadFile(fixture(t, "phased_report_skipped_capped.json"))
	if err != nil {
		t.Fatal(err)
	}
	bad := strings.Replace(string(b), `"code": "binary"`, `"code": "outro"`, 1)
	p := filepath.Join(t.TempDir(), "r.json")
	if err := os.WriteFile(p, []byte(bad), 0o600); err != nil {
		t.Fatal(err)
	}
	rc, _, errOut := runValidate(p)
	if rc != 1 {
		t.Fatalf("rc=%d", rc)
	}
	if strings.Count(strings.TrimRight(errOut, "\n"), "\n") != 0 || strings.TrimSpace(errOut) == "" {
		t.Fatalf("stderr deve ter uma linha só: %q", errOut)
	}
	if strings.Contains(errOut, "não") {
		t.Fatalf("o erro não copia o conteúdo do relatório: %q", errOut)
	}
}

func TestUnknownTopLevelFieldExitsOne(t *testing.T) {
	b, err := os.ReadFile(fixture(t, "phased_report_minimal.json"))
	if err != nil {
		t.Fatal(err)
	}
	bad := strings.Replace(string(b), `"schema_version"`, `"campo_novo": 1, "schema_version"`, 1)
	p := filepath.Join(t.TempDir(), "r.json")
	if err := os.WriteFile(p, []byte(bad), 0o600); err != nil {
		t.Fatal(err)
	}
	if rc, _, _ := runValidate(p); rc != 1 {
		t.Fatalf("rc=%d", rc)
	}
}

func TestMissingArgOrFileExitsTwo(t *testing.T) {
	if rc, _, _ := runValidate(); rc != 2 {
		t.Fatalf("sem argumento: rc=%d", rc)
	}
	if rc, _, _ := runValidate(filepath.Join(t.TempDir(), "nao-existe.json")); rc != 2 {
		t.Fatalf("arquivo inexistente: rc=%d", rc)
	}
}
