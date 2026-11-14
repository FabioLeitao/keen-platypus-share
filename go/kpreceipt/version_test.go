package kpreceipt

import (
	"errors"
	"os"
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

func TestParseRunReceipt_newerMinor(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/newer_minor_version.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if !errors.Is(err, ErrNewerMinor) {
		t.Fatalf("expected ErrNewerMinor, got %v", err)
	}
}

func TestParseRunReceipt_unsupportedMajor(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/unsupported_major_version.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if !errors.Is(err, ErrUnsupportedMajor) {
		t.Fatalf("expected ErrUnsupportedMajor, got %v", err)
	}
}

func TestParseRunReceipt_unknownFieldStillRejectedAtSupportedMinor(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/unknown_field.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if err == nil {
		t.Fatal("expected error")
	}
	if errors.Is(err, ErrNewerMinor) || errors.Is(err, ErrUnsupportedMajor) {
		t.Fatalf("unknown field must not masquerade as version error: %v", err)
	}
	if !strings.Contains(strings.ToLower(err.Error()), "unknown field") {
		t.Fatalf("got %v", err)
	}
}
