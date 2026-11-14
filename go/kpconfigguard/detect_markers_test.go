package kpconfigguard

import (
	"strings"
	"testing"
)

func TestDetectSuppressionMarkers_addedLinesOnly(t *testing.T) {
	head := strings.Repeat("b", 40)
	in := DiffInput{
		HeadSHA: head,
		AddedLines: []AddedLine{
			{Path: "main.go", Line: 10, Text: "x = 1  # nosec"},
			{Path: "notes.md", Line: 3, Text: "ignore nosemgrep here"},
		},
	}
	out := Analyze(in)
	var markers []Finding
	for _, f := range out.Findings {
		if f.RuleID == SuppressionMarkerAddedRule {
			markers = append(markers, f)
		}
	}
	if len(markers) != 2 {
		t.Fatalf("got %d %+v", len(markers), markers)
	}
	if markers[1].ToolSeverity != "info" {
		t.Fatalf("md severity %q", markers[1].ToolSeverity)
	}
	if !strings.Contains(markers[0].Message, "nosec") {
		t.Fatalf("message %q", markers[0].Message)
	}
	if strings.Contains(markers[0].Message, "x = 1") {
		t.Fatal("must not echo line text")
	}
}

func TestDetectSuppressionMarkers_ignoresContextAndRemoved(t *testing.T) {
	in := DiffInput{
		HeadSHA: strings.Repeat("b", 40),
		AddedLines: []AddedLine{
			{Path: "main.go", Line: 1, Text: "git commit --no-verify"},
		},
	}
	out := Analyze(in)
	for _, f := range out.Findings {
		if f.RuleID == SuppressionMarkerAddedRule {
			t.Fatalf("unexpected %v", f)
		}
	}
}

func TestSuppressionMarkers_eachCatalogEntry(t *testing.T) {
	samples := map[string]string{
		"nosemgrep":                  "x nosemgrep",
		"# nosec":                    "pwd = 'x'  # nosec",
		"#nosec":                     "pwd = 'x'  #nosec",
		"# noqa":                     "import os  # noqa",
		"gitleaks:allow":             "secret gitleaks:allow",
		"//nolint":                   "//nolint:errcheck",
		"# shellcheck disable":       "# shellcheck disable=SC2086",
		"# hadolint ignore":          "# hadolint ignore=DL3006",
		"NOSONAR":                    "void m() { } // NOSONAR",
		"# pragma: allowlist secret": "# pragma: allowlist secret",
		"// #nosec":                  "// #nosec",
		"# kics-scan disable":        "# kics-scan disable=fd54f200",
	}
	names := SuppressionMarkerNames()
	if len(names) != len(samples) {
		t.Fatalf("names %d samples %d", len(names), len(samples))
	}
	head := strings.Repeat("b", 40)
	for _, name := range names {
		text, ok := samples[name]
		if !ok {
			t.Fatalf("missing sample for %q", name)
		}
		in := DiffInput{
			HeadSHA:    head,
			AddedLines: []AddedLine{{Path: "f.py", Line: 1, Text: text}},
		}
		out := detectSuppressionMarkers(in)
		if len(out) != 1 {
			t.Fatalf("%q: got %d findings", name, len(out))
		}
		if !strings.Contains(out[0].Message, name) {
			t.Fatalf("%q: message %q", name, out[0].Message)
		}
	}
}

func TestSuppressionMarkers_onlyAddedLinesInContract(t *testing.T) {
	// kp-diff-prep supplies added_lines only; removed/context hunks never appear here.
	in := DiffInput{
		HeadSHA:    strings.Repeat("b", 40),
		AddedLines: []AddedLine{},
	}
	if len(detectSuppressionMarkers(in)) != 0 {
		t.Fatal("expected no findings without added lines")
	}
}
