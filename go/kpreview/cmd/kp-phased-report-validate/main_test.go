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

// D5.25-10 (docs/desenho/5.25.md): the report with signals, unanswered, outcome and the 5.24 fields passes.
func TestSignalsReportExitsZero(t *testing.T) {
	rc, out, errs := runValidate(fixture(t, "phased_report_signals.json"))
	if rc != 0 || out != "ok\n" {
		t.Fatalf("rc=%d out=%q err=%q", rc, out, errs)
	}
}

// D5.28-13: --log <file> checks a run log; 0 with the testdata, 1 with a refused line.
func TestLogFlag(t *testing.T) {
	rc, out, errOut := runValidate("--log", fixture(t, "phased_run_log_full.jsonl"))
	if rc != 0 || out != "ok\n" {
		t.Fatalf("rc=%d out=%q err=%q", rc, out, errOut)
	}
	b, err := os.ReadFile(fixture(t, "phased_run_log_refused.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	for _, bad := range []string{
		strings.Replace(string(b), `"reason":"usage_error"`, `"reason":"outro"`, 1),
		strings.Replace(string(b), `"v":1,"ev":"outcome"`, `"v":1,"ev":"outcome","extra":true`, 1),
	} {
		p := filepath.Join(t.TempDir(), "l.jsonl")
		if err := os.WriteFile(p, []byte(bad), 0o600); err != nil {
			t.Fatal(err)
		}
		rc, _, errOut := runValidate("--log", p)
		if rc != 1 {
			t.Fatalf("rc=%d", rc)
		}
		if strings.Count(strings.TrimRight(errOut, "\n"), "\n") != 0 || strings.Contains(errOut, "outro") {
			t.Fatalf("stderr: uma linha, sem o conteúdo do log: %q", errOut)
		}
	}
	if rc, _, _ := runValidate("--log"); rc != 2 {
		t.Fatalf("--log sem arquivo: rc=%d", rc)
	}
}
