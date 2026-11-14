package main

import (
	"bytes"
	"os"
	"path/filepath"
	"testing"
)

func TestValidateSuppressions_rejectsBeyondHorizon(t *testing.T) {
	dir := t.TempDir()
	sup := filepath.Join(dir, "suppressions.json")
	raw := `{
  "schema_version": "1.0",
  "suppressions": [{
    "fingerprint": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    "reason": "test",
    "owner": "o@example.com",
    "expires_at": "9999-12-31T23:59:59Z"
  }]
}`
	if err := os.WriteFile(sup, []byte(raw), 0o644); err != nil {
		t.Fatal(err)
	}
	var stderr bytes.Buffer
	code := run([]string{"validate", sup, "--max-suppression-days", "365"}, &bytes.Buffer{}, &stderr)
	if code != 1 {
		t.Fatalf("exit %d stderr %s", code, stderr.String())
	}
}
