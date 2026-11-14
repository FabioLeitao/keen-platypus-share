package kpbaseline

import (
	"errors"
	"strings"
	"testing"
)

func TestParseSchemaVersion(t *testing.T) {
	major, minor, err := ParseSchemaVersion("1")
	if err != nil || major != 1 || minor != 0 {
		t.Fatalf("1 -> 1.0: %d.%d err=%v", major, minor, err)
	}
	major, minor, err = ParseSchemaVersion("1.0")
	if err != nil || major != 1 || minor != 0 {
		t.Fatalf("1.0: %d.%d err=%v", major, minor, err)
	}
	if _, _, err := ParseSchemaVersion("1.0.0"); err == nil {
		t.Fatal("expected reject 1.0.0")
	}
}

func TestParseBaseline_unsupportedMajor(t *testing.T) {
	raw := `{
  "schema_version": "2.0",
  "mission": "code-security",
  "updated_at": "2026-09-26T12:00:00Z",
  "findings": []
}`
	_, err := ParseBaseline(strings.NewReader(raw))
	if !errors.Is(err, ErrUnsupportedMajor) {
		t.Fatalf("expected ErrUnsupportedMajor, got %v", err)
	}
}
