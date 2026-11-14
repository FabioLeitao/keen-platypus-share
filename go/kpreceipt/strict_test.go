package kpreceipt

import (
	"os"
	"strings"
	"testing"
)

func TestCheckStrictJSON_goldensPass(t *testing.T) {
	for _, file := range []string{
		"receipt_clean.json",
		"receipt_with_findings.json",
		"receipt_incomplete_failed_tool.json",
		"receipt_identity_1_2.json",
	} {
		raw := readFile(t, testdataPath(t, file))
		if err := checkStrictJSON(raw); err != nil {
			t.Fatalf("%s: %v", file, err)
		}
	}
}

func TestParseRunReceipt_duplicateTopLevelFindings(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	// Append a second findings key (last-wins would hide findings in encoding/json).
	mutated := strings.TrimSpace(string(raw))
	if !strings.HasSuffix(mutated, "}") {
		t.Fatal("unexpected golden shape")
	}
	mutated = mutated[:len(mutated)-1] + `,"findings":[]}`
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err == nil {
		t.Fatal("expected duplicate findings rejection")
	}
	if !strings.Contains(err.Error(), "duplicate key") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_duplicateNestedToolKey(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mutated := strings.Replace(string(raw), `"coverage": "completed"`, `"coverage": "completed", "coverage": "failed"`, 1)
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err == nil {
		t.Fatal("expected duplicate nested key rejection")
	}
	if !strings.Contains(err.Error(), "duplicate key") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_duplicateNestedLocationKey(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	mutated := strings.Replace(string(raw), `"start_line": 10`, `"start_line": 10, "start_line": 11`, 1)
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err == nil {
		t.Fatal("expected duplicate location key rejection")
	}
	if !strings.Contains(err.Error(), "duplicate key") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_trailingJSONObject(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mutated := strings.TrimSpace(string(raw)) + `{"x":1}`
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err == nil {
		t.Fatal("expected trailing data rejection")
	}
	if !strings.Contains(err.Error(), "trailing data") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_trailingGarbage(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mutated := strings.TrimSpace(string(raw)) + "garbage"
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err == nil {
		t.Fatal("expected trailing garbage rejection")
	}
	if !strings.Contains(err.Error(), "trailing data") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_trailingWhitespaceAllowed(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mutated := strings.TrimSpace(string(raw)) + "\n\t \r\n"
	_, err := ParseRunReceipt(strings.NewReader(mutated))
	if err != nil {
		t.Fatalf("expected valid with trailing whitespace: %v", err)
	}
}

func nestJSONObjects(depth int) string {
	if depth == 0 {
		return "1"
	}
	return `{"a":` + nestJSONObjects(depth-1) + `}`
}

func TestParseRunReceipt_strictDepthExceeded(t *testing.T) {
	// Root + nest(64) tries to open one more object than maxStrictJSONDepth allows.
	payload := `{"top":` + nestJSONObjects(64) + `}`
	if err := checkStrictJSON([]byte(payload)); err == nil {
		t.Fatal("expected depth error")
	} else if !strings.Contains(err.Error(), "depth exceeds") {
		t.Fatalf("got %v", err)
	}
}

func TestCheckStrictJSON_validGoldenFilesViaParse(t *testing.T) {
	path := testdataPath(t, "receipt_clean.json")
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	if _, err := ParseRunReceipt(f); err != nil {
		t.Fatal(err)
	}
}
