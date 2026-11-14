package kpreceipt

import (
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestSchemaVersionCanonical_acceptedRejected(t *testing.T) {
	accepted := []string{"1", "1.0", "1.2", "0", "10.20"}
	for _, v := range accepted {
		if err := validateCanonicalSchemaVersion(v); err != nil {
			t.Fatalf("expected accept %q: %v", v, err)
		}
		major, minor, err := ParseSchemaVersion(v)
		if err != nil {
			t.Fatalf("ParseSchemaVersion %q: %v", v, err)
		}
		if v == "1" || v == "1.0" {
			if major != 1 || minor != 0 {
				t.Fatalf("%q -> %d.%d", v, major, minor)
			}
		}
	}
	rejected := []string{"01", "1.00", "+1", "1.+2", " 1", "1 ", "1.", ".1", "1.2.3", ""}
	for _, v := range rejected {
		if err := validateCanonicalSchemaVersion(v); err == nil {
			t.Fatalf("expected reject %q", v)
		}
	}
}

func TestSchemaVersionPattern_schemaParity(t *testing.T) {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	schemaPath := filepath.Join(filepath.Dir(file), "..", "..", "schemas", "kp-run-receipt.v1.schema.json")
	b, err := os.ReadFile(schemaPath)
	if err != nil {
		t.Fatal(err)
	}
	var doc map[string]any
	if err := json.Unmarshal(b, &doc); err != nil {
		t.Fatal(err)
	}
	props, ok := doc["properties"].(map[string]any)
	if !ok {
		t.Fatal("properties")
	}
	sv, ok := props["schema_version"].(map[string]any)
	if !ok {
		t.Fatal("schema_version")
	}
	pat, ok := sv["pattern"].(string)
	if !ok {
		t.Fatal("pattern")
	}
	if pat != schemaVersionPattern {
		t.Fatalf("schema pattern drift: got %q want %q", pat, schemaVersionPattern)
	}
}

func TestParseRunReceipt_nonCanonicalSchemaVersionRejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	for _, bad := range []string{"+1", " 1", "01", "1.00"} {
		mut := strings.Replace(string(raw), `"schema_version": "1"`, `"schema_version": "`+bad+`"`, 1)
		_, err := ParseRunReceipt(strings.NewReader(mut))
		if err == nil {
			t.Fatalf("expected reject schema_version %q", bad)
		}
	}
}
