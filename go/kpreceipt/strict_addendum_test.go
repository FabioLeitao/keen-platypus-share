package kpreceipt

import (
	"strings"
	"testing"
)

func TestStrictJSON_duplicateKeyInSecondToolsElementPath(t *testing.T) {
	payload := `{
  "tools": [
    {"name": "a", "version": "1", "coverage": "completed"},
    {"name": "b", "version": "1", "coverage": "completed", "coverage": "failed"}
  ]
}`
	err := checkStrictJSON([]byte(payload))
	if err == nil {
		t.Fatal("expected duplicate key error")
	}
	if !strings.Contains(err.Error(), "$.tools[1]") {
		t.Fatalf("expected tools[1] in path, got %v", err)
	}
}

func TestStrictJSON_trailingNBSPRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mut := strings.TrimSpace(string(raw)) + "\xc2\xa0"
	err := checkStrictJSON([]byte(mut))
	if err == nil || !strings.Contains(err.Error(), "trailing data") {
		t.Fatalf("got %v", err)
	}
}

func TestStrictJSON_trailingNELAndVTRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	base := strings.TrimSpace(string(raw))
	for _, extra := range []struct {
		name string
		b    []byte
	}{
		{"NEL", []byte{0x85}},
		{"VT", []byte{0x0b}},
		{"FF", []byte{0x0c}},
	} {
		t.Run(extra.name, func(t *testing.T) {
			mut := append([]byte(base), extra.b...)
			err := checkStrictJSON(mut)
			if err == nil || !strings.Contains(err.Error(), "trailing data") {
				t.Fatalf("got %v", err)
			}
		})
	}
}

func TestStrictJSON_trailingJSONWhitespaceAllowed(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	mut := strings.TrimSpace(string(raw)) + " \t\n\r"
	if err := checkStrictJSON([]byte(mut)); err != nil {
		t.Fatalf("expected JSON whitespace suffix allowed: %v", err)
	}
}
