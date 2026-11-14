package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpconfigguard"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRunNoArgsExits2(t *testing.T) {
	if run(nil, &bytes.Buffer{}, &bytes.Buffer{}) != 2 {
		t.Fatal("expected exit 2")
	}
}

func TestRunGoldenFindingsValidateAsReceipt(t *testing.T) {
	dir := t.TempDir()
	diff := filepath.Join(dir, "diff.json")
	out := filepath.Join(dir, "out.json")
	src := filepath.Join("..", "..", "testdata", "diff_config_changed.json")
	data, err := os.ReadFile(src)
	if err != nil {
		t.Fatal(err)
	}
	var in kpconfigguard.DiffInput
	if err := json.Unmarshal(data, &in); err != nil {
		t.Fatal(err)
	}
	in.AddedLines = []kpconfigguard.AddedLine{
		{Path: "pkg/a.go", Line: 42, Text: "//nolint:errcheck"},
	}
	data, err = json.Marshal(in)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(diff, data, 0o644); err != nil {
		t.Fatal(err)
	}
	if run([]string{"--diff-json", diff, "--out", out}, &bytes.Buffer{}, &bytes.Buffer{}) != 0 {
		t.Fatal("run failed")
	}
	raw, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	var guardOut kpconfigguard.Output
	if err := json.Unmarshal(raw, &guardOut); err != nil {
		t.Fatal(err)
	}
	receipt := &kpreceipt.RunReceipt{
		SchemaVersion:      "1.2",
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            strings.Repeat("a", 40),
		HeadSHA:            strings.Repeat("b", 40),
		Scope:              "diff",
		InstructionsDigest: strings.Repeat("c", 64),
		Tools: []kpreceipt.ToolRecord{{
			Name: kpconfigguard.ToolName, Coverage: kpreceipt.CoverageCompleted, Version: "dev",
		}},
		Egress: kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		Timings: kpreceipt.Timings{
			StartedAt: "2026-09-28T12:00:00Z", FinishedAt: "2026-09-28T12:00:01Z",
		},
		Findings: kpconfigguard.ToReceiptFindings(guardOut.Findings),
	}
	if err := kpreceipt.ValidateRunReceipt(receipt); err != nil {
		t.Fatal(err)
	}
}

func TestRunIncompleteDiffExits4(t *testing.T) {
	dir := t.TempDir()
	diff := filepath.Join(dir, "diff.json")
	out := filepath.Join(dir, "out.json")
	body := `{"changed_files":[]}`
	if err := os.WriteFile(diff, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	if run([]string{"--diff-json", diff, "--out", out}, &bytes.Buffer{}, &bytes.Buffer{}) != 4 {
		t.Fatal("omitted added_lines must exit 4")
	}
}
