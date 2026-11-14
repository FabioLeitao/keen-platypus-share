package kpconfigguard

import (
	"strings"
	"testing"
)

func TestParseUnifiedAdded_hunkStart(t *testing.T) {
	diff := "" +
		"diff --git a/main.go b/main.go\n" +
		"--- a/main.go\n" +
		"+++ b/main.go\n" +
		"@@ -9,0 +10,1 @@\n" +
		"+x = 1  # nosec\n"
	lines := ParseUnifiedAdded(diff)
	if len(lines) != 1 || lines[0].Line != 10 || lines[0].Path != "main.go" {
		t.Fatalf("%+v", lines)
	}
	if !strings.Contains(lines[0].Text, "nosec") {
		t.Fatal(lines[0].Text)
	}
}

func TestDetectKicsScanDisable(t *testing.T) {
	in := DiffInput{
		HeadSHA: strings.Repeat("b", 40),
		AddedLines: []AddedLine{
			{Path: "Dockerfile", Line: 1, Text: "# kics-scan disable=fd54f200"},
		},
	}
	out := Analyze(in)
	if len(out.Findings) != 1 || !strings.Contains(out.Findings[0].Message, "kics-scan") {
		t.Fatalf("%+v", out.Findings)
	}
}
