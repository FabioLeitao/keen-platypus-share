package main

import (
	"strings"
	"testing"
)

func TestParsePRCommentDryRunOutput(t *testing.T) {
	out := "TARGET: o/r#9 pkg/a.go:3\nBODY:\nline1\nline2\n"
	target, body := parsePRCommentDryRunOutput(out)
	if target != "o/r#9 pkg/a.go:3" || !strings.Contains(body, "line2") {
		t.Fatalf("%q %q", target, body)
	}
}
