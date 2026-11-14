package kpreceipt

import (
	"os"
	"strings"
	"testing"
)

func TestValidateRFC3339UTC_rejectsOffsetAndGarbage(t *testing.T) {
	if err := validateRFC3339UTC("2026-09-26T12:00:00Z"); err != nil {
		t.Fatalf("Z: %v", err)
	}
	if err := validateRFC3339UTC("2026-09-26T12:00:00+00:00"); err == nil {
		t.Fatal("offset must be rejected")
	}
	if err := validateRFC3339UTC("not-a-time"); err == nil {
		t.Fatal("garbage must be rejected")
	}
}

func TestParseRunReceipt_negativeUsageRejected(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/negative_usage.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if err == nil || !strings.Contains(err.Error(), "usage") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_timingOffsetRejected(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/timing_offset.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if err == nil || !strings.Contains(strings.ToLower(err.Error()), "utc") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_repoTooLong(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/repo_too_long.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if err == nil || !strings.Contains(err.Error(), "repo") {
		t.Fatalf("got %v", err)
	}
}
