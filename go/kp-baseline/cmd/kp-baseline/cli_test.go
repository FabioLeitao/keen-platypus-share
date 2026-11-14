package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRunNoArgsExits2(t *testing.T) {
	var stderr bytes.Buffer
	if run(nil, &bytes.Buffer{}, &stderr) != 2 {
		t.Fatal("expected exit 2")
	}
}

func TestValidateBaselineGolden(t *testing.T) {
	path := filepath.Join("..", "..", "testdata", "baseline_valid.json")
	var stdout, stderr bytes.Buffer
	code := run([]string{"validate", path}, &stdout, &stderr)
	if code != 0 {
		t.Fatalf("exit %d stderr %s", code, stderr.String())
	}
	if !strings.Contains(stdout.String(), "valid baseline") {
		t.Fatalf("stdout: %s", stdout.String())
	}
}

func TestFreezeRefusesOverwrite(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "baseline.json")
	existing := filepath.Join("..", "..", "testdata", "baseline_valid.json")
	data, err := os.ReadFile(existing)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(out, data, 0o644); err != nil {
		t.Fatal(err)
	}
	findings := filepath.Join(dir, "findings.json")
	if err := os.WriteFile(findings, []byte(`{"findings":[{"rule_id":"r","tool":"semgrep","location":{"path":"pkg/x.go","start_line":1,"end_line":1,"snapshot_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},"tool_severity":"HIGH","candidate_state":"confirmed"}]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	code := run([]string{"freeze", "--findings", findings, "--out", out}, &stdout, &stderr)
	if code != 1 {
		t.Fatalf("exit %d stderr %s stdout %s", code, stderr.String(), stdout.String())
	}
	if !strings.Contains(stderr.String(), "baseline_exists") {
		t.Fatalf("stderr: %s", stderr.String())
	}
}

func TestClassifyCountsNew(t *testing.T) {
	dir := t.TempDir()
	findings := filepath.Join(dir, "findings.json")
	if err := os.WriteFile(findings, []byte(`{"findings":[{"rule_id":"go.lang.security.unsafe","tool":"semgrep","location":{"path":"pkg/new.go","start_line":1,"end_line":1,"snapshot_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},"tool_severity":"ERROR","candidate_state":"confirmed"}]}`), 0o644); err != nil {
		t.Fatal(err)
	}
	baseline := filepath.Join("..", "..", "testdata", "baseline_valid.json")
	var stdout bytes.Buffer
	code := run([]string{"classify", "--baseline", baseline, "--findings", findings, "--now", "2026-09-26T12:00:00Z"}, &stdout, &bytes.Buffer{})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	if !strings.Contains(stdout.String(), `"new": 1`) {
		t.Fatalf("stdout: %s", stdout.String())
	}
}
