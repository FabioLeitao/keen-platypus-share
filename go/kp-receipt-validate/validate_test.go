package main

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func goldenPath(name string) string {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		panic("caller")
	}
	return filepath.Join(filepath.Dir(file), "..", "kpreceipt", "testdata", name)
}

func TestRunValidateUsage(t *testing.T) {
	if code := runValidate(nil, strings.NewReader(""), &bytes.Buffer{}, &bytes.Buffer{}); code != 2 {
		t.Fatalf("got exit %d", code)
	}
}

func TestRunValidateCleanGolden(t *testing.T) {
	var stdout bytes.Buffer
	code := runValidate([]string{goldenPath("receipt_clean.json")}, nil, &stdout, &bytes.Buffer{})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	out := stdout.String()
	if !strings.Contains(out, `"valid":true`) || !strings.Contains(out, `"verdict":"clean"`) {
		t.Fatalf("stdout %q", out)
	}
	if strings.Contains(out, `"complete"`) {
		t.Fatalf("legacy complete key must not appear: %q", out)
	}
}

func TestRunValidateDismissedFindingCounts(t *testing.T) {
	raw, err := os.ReadFile(goldenPath("receipt_with_findings.json"))
	if err != nil {
		t.Fatal(err)
	}
	mut := strings.Replace(string(raw), `"candidate_state": "suspected"`, `"candidate_state": "dismissed"`, 1)
	var stdout bytes.Buffer
	code := runValidate([]string{"-"}, strings.NewReader(mut), &stdout, &bytes.Buffer{})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	out := stdout.String()
	if !strings.Contains(out, `"verdict":"clean"`) || !strings.Contains(out, `"has_findings":false`) {
		t.Fatalf("dismissed must not count as active: %q", out)
	}
	if !strings.Contains(out, `"active_findings":0`) || !strings.Contains(out, `"total_findings":1`) {
		t.Fatalf("counts: %q", out)
	}
}

func TestRunValidateStdin(t *testing.T) {
	raw, err := os.ReadFile(goldenPath("receipt_clean.json"))
	if err != nil {
		t.Fatal(err)
	}
	var stdout bytes.Buffer
	code := runValidate([]string{"-"}, bytes.NewReader(raw), &stdout, &bytes.Buffer{})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
}

func TestRunValidateInvalidGolden(t *testing.T) {
	var stderr bytes.Buffer
	code := runValidate([]string{goldenPath("invalid/bad_sha.json")}, nil, &bytes.Buffer{}, &stderr)
	if code != 1 {
		t.Fatalf("exit %d", code)
	}
	if !strings.Contains(stderr.String(), "base_sha") {
		t.Fatalf("stderr %q", stderr.String())
	}
}

func TestRunValidateNewerMinorExit3(t *testing.T) {
	var stderr bytes.Buffer
	code := runValidate([]string{goldenPath("invalid/newer_minor_version.json")}, nil, &bytes.Buffer{}, &stderr)
	if code != 3 {
		t.Fatalf("exit %d", code)
	}
	if !strings.Contains(stderr.String(), "newer_minor:") {
		t.Fatalf("stderr %q", stderr.String())
	}
}

func TestRunValidate_neverCleanWhenToolsCaseVariantHidesFailed(t *testing.T) {
	raw, err := os.ReadFile(goldenPath("receipt_incomplete_failed_tool.json"))
	if err != nil {
		t.Fatal(err)
	}
	mutated := strings.TrimSpace(string(raw))
	if !strings.HasSuffix(mutated, "}") {
		t.Fatal("unexpected golden shape")
	}
	mutated = mutated[:len(mutated)-1] + `,"Tools":[{"name":"semgrep","version":"1.0.0","coverage":"completed"}]}`
	var stdout, stderr bytes.Buffer
	code := runValidate([]string{"-"}, strings.NewReader(mutated), &stdout, &stderr)
	if code == 0 && strings.Contains(stdout.String(), `"verdict":"clean"`) && strings.Contains(stdout.String(), `"no_tool_failed":true`) {
		t.Fatalf("must not emit clean+no_tool_failed; stdout=%s stderr=%s", stdout.String(), stderr.String())
	}
}

func TestRunValidateUnsupportedMajorExit3(t *testing.T) {
	var stderr bytes.Buffer
	code := runValidate([]string{goldenPath("invalid/unsupported_major_version.json")}, nil, &bytes.Buffer{}, &stderr)
	if code != 3 {
		t.Fatalf("exit %d", code)
	}
	if !strings.Contains(stderr.String(), "unsupported_major:") {
		t.Fatalf("stderr %q", stderr.String())
	}
}
