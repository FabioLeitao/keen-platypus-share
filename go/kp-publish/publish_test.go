package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNvdLink(t *testing.T) {
	if nvdLink("CVE-2024-1234") == "" {
		t.Fatal("cve")
	}
	if nvdLink("KP-TEST-RULE") != "" {
		t.Fatal("non-cve")
	}
}

func TestParseUnknownOption(t *testing.T) {
	opt := parsePublishArgs([]string{"--nope"})
	if !strings.Contains(opt.usage, "desconhecida") {
		t.Fatalf("%q", opt.usage)
	}
}

func TestCommentToRegex(t *testing.T) {
	m := commentRE.FindStringSubmatch("pr:DataBoar/keen-platypus#99")
	if m == nil || m[1] != "pr" || m[4] != "99" {
		t.Fatalf("%v", m)
	}
}

func TestJsonlAndEnvelope(t *testing.T) {
	root := findRepo(t)
	src := filepath.Join(root, "tests", "fixtures", "envelopes", "valid-minimal.json")
	out := t.TempDir()
	code := runPublish([]string{
		"--findings", src, "--out-dir", out, "--name", "unit-jsonl", "--format", "jsonl",
	}, os.Args[0], os.Stdout, os.Stderr)
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	matches, _ := filepath.Glob(filepath.Join(out, "*_unit-jsonl.jsonl"))
	if len(matches) != 1 {
		t.Fatalf("jsonl files=%v", matches)
	}
}

func findRepo(t *testing.T) string {
	t.Helper()
	dir, _ := os.Getwd()
	for i := 0; i < 6; i++ {
		if _, err := os.Stat(filepath.Join(dir, "tests", "fixtures", "envelopes", "valid-minimal.json")); err == nil {
			return dir
		}
		dir = filepath.Dir(dir)
	}
	t.Fatal("repo root not found")
	return ""
}
