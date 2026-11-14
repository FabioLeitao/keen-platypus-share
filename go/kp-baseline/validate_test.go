package kpbaseline

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func testdataPath(t *testing.T, elem ...string) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "testdata", filepath.Join(elem...))
}

func readFile(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestParseBaseline_rejectsCaseVariantFindingsKey(t *testing.T) {
	raw := readFile(t, testdataPath(t, "baseline_valid.json"))
	mutated := strings.TrimSpace(string(raw))
	if !strings.HasSuffix(mutated, "}") {
		t.Fatal("unexpected golden shape")
	}
	mutated = mutated[:len(mutated)-1] + `,"Findings":[]}`
	_, err := ParseBaseline(strings.NewReader(mutated))
	if err == nil || !strings.Contains(err.Error(), "case-variant duplicate") {
		t.Fatalf("got %v", err)
	}
}

func TestParseSuppressions_rejectsWrongCaseSchemaVersion(t *testing.T) {
	raw := readFile(t, testdataPath(t, "suppressions_valid.json"))
	mutated := strings.Replace(string(raw), `"schema_version"`, `"Schema_version"`, 1)
	_, err := ParseSuppressions(strings.NewReader(mutated))
	if err == nil || !strings.Contains(err.Error(), "must be spelled exactly") {
		t.Fatalf("got %v", err)
	}
}

func TestGoldenValidBaseline(t *testing.T) {
	f, err := os.Open(testdataPath(t, "baseline_valid.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	doc, err := ParseBaseline(f)
	if err != nil {
		t.Fatalf("expected valid baseline: %v", err)
	}
	if len(doc.Findings) != 1 || doc.Findings[0].Tool != "semgrep" {
		t.Fatalf("unexpected doc: %+v", doc)
	}
}

func TestGoldenValidSuppressions(t *testing.T) {
	f, err := os.Open(testdataPath(t, "suppressions_valid.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	doc, err := ParseSuppressions(f)
	if err != nil {
		t.Fatalf("expected valid suppressions: %v", err)
	}
	if len(doc.Suppressions) != 1 {
		t.Fatalf("unexpected doc: %+v", doc)
	}
}

func TestRejectSuppressionMissingReason(t *testing.T) {
	raw := `{
  "schema_version": "1.0",
  "suppressions": [{
    "fingerprint": "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    "reason": "",
    "owner": "alice",
    "expires_at": "2026-12-31T23:59:59Z"
  }]
}`
	_, err := ParseSuppressions(strings.NewReader(raw))
	if err == nil || !strings.Contains(err.Error(), "reason") {
		t.Fatalf("expected reason error, got %v", err)
	}
}

func TestRejectSuppressionMissingOwner(t *testing.T) {
	raw := `{
  "schema_version": "1.0",
  "suppressions": [{
    "fingerprint": "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    "reason": "documented risk",
    "owner": "   ",
    "expires_at": "2026-12-31T23:59:59Z"
  }]
}`
	_, err := ParseSuppressions(strings.NewReader(raw))
	if err == nil || !strings.Contains(err.Error(), "owner") {
		t.Fatalf("expected owner error, got %v", err)
	}
}

func TestRejectInvalidExpiresAt(t *testing.T) {
	cases := []struct {
		name string
		at   string
	}{
		{"offset_not_z", "2026-12-31T23:59:59+00:00"},
		{"garbage", "not-a-time"},
		{"missing_z", "2026-12-31T23:59:59"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			raw := `{
  "schema_version": "1.0",
  "suppressions": [{
    "fingerprint": "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    "reason": "ok",
    "owner": "bob",
    "expires_at": "` + tc.at + `"
  }]
}`
			_, err := ParseSuppressions(strings.NewReader(raw))
			if err == nil || !strings.Contains(strings.ToLower(err.Error()), "z suffix") {
				t.Fatalf("expected RFC3339 UTC Z error, got %v", err)
			}
		})
	}
}

func TestDuplicateFingerprint(t *testing.T) {
	t.Run("baseline", func(t *testing.T) {
		f, err := os.Open(testdataPath(t, "invalid", "duplicate_fingerprint_baseline.json"))
		if err != nil {
			t.Fatal(err)
		}
		defer f.Close()
		_, err = ParseBaseline(f)
		if err == nil || !strings.Contains(err.Error(), "duplicate") {
			t.Fatalf("expected duplicate fingerprint error, got %v", err)
		}
	})
	t.Run("suppressions", func(t *testing.T) {
		fp := "1111111111111111111111111111111111111111111111111111111111111111"
		raw := `{
  "schema_version": "1.0",
  "suppressions": [
    {"fingerprint": "` + fp + `", "reason": "a", "owner": "x", "expires_at": "2026-12-31T23:59:59Z"},
    {"fingerprint": "` + fp + `", "reason": "b", "owner": "y", "expires_at": "2026-12-31T23:59:59Z"}
  ]
}`
		_, err := ParseSuppressions(strings.NewReader(raw))
		if err == nil || !strings.Contains(err.Error(), "duplicate") {
			t.Fatalf("expected duplicate fingerprint error, got %v", err)
		}
	})
}

func TestNewerMinorRejectedExplicitly(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid", "newer_minor_baseline.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseBaseline(f)
	if !errors.Is(err, ErrNewerMinor) {
		t.Fatalf("expected ErrNewerMinor, got %v", err)
	}
}

func TestParseBaseline_unknownFieldRejected(t *testing.T) {
	raw := string(readFile(t, testdataPath(t, "baseline_valid.json")))
	raw = strings.Replace(raw, `"mission": "code-security",`, `"mission": "code-security", "extra": true,`, 1)
	_, err := ParseBaseline(strings.NewReader(raw))
	if err == nil || !strings.Contains(strings.ToLower(err.Error()), "unknown field") {
		t.Fatalf("expected unknown field error, got %v", err)
	}
}

func TestParseSuppressions_missingExpiresAtRejected(t *testing.T) {
	raw := `{
  "schema_version": "1.0",
  "suppressions": [{
    "fingerprint": "2222222222222222222222222222222222222222222222222222222222222222",
    "reason": "ok",
    "owner": "bob"
  }]
}`
	_, err := ParseSuppressions(strings.NewReader(raw))
	if err == nil {
		t.Fatal("expected error for missing expires_at")
	}
}
