package kpconfigguard

import (
	"errors"
	"strings"
	"testing"
)

func TestParseDiffInput_omittedAddedLinesIsIncomplete(t *testing.T) {
	raw := `{"changed_files":[],"head_sha":"` + strings.Repeat("b", 40) + `"}`
	_, err := ParseDiffInput(strings.NewReader(raw))
	if !errors.Is(err, ErrIncomplete) {
		t.Fatalf("got %v", err)
	}
}

func TestParseDiffInput_emptyAddedLinesIsComplete(t *testing.T) {
	raw := `{"changed_files":[],"added_lines":[],"head_sha":"` + strings.Repeat("b", 40) + `"}`
	in, err := ParseDiffInput(strings.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	if in.AddedLines == nil || len(in.AddedLines) != 0 {
		t.Fatalf("%+v", in.AddedLines)
	}
}
