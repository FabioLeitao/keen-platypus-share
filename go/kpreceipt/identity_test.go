package kpreceipt

import (
	"bytes"
	"encoding/json"
	"os"
	"strings"
	"testing"
)

func TestGoldenReceiptFilesStillParse(t *testing.T) {
	for _, name := range []string{
		"receipt_clean.json",
		"receipt_with_findings.json",
		"receipt_incomplete_failed_tool.json",
		"receipt_incomplete_with_findings.json",
	} {
		path := testdataPath(t, name)
		raw, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		_, err = ParseRunReceipt(bytes.NewReader(raw))
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
	}
}

func TestParseRunReceipt_identityFieldsV11(t *testing.T) {
	f, err := os.Open(testdataPath(t, "receipt_identity_1_1.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	receipt, err := ParseRunReceipt(f)
	if err != nil {
		t.Fatal(err)
	}
	if receipt.Harness == nil || receipt.Harness.Name != "zero" {
		t.Fatalf("harness: %+v", receipt.Harness)
	}
	if receipt.Tools[0].Digest == "" {
		t.Fatal("expected tools[].digest")
	}
}

func TestParseRunReceipt_identityOnV10Rejected(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	var obj map[string]any
	if err := json.Unmarshal(raw, &obj); err != nil {
		t.Fatal(err)
	}
	obj["harness"] = map[string]string{
		"name": "zero", "version": "1", "mode": "headless", "profile": "default",
	}
	encoded, err := json.Marshal(obj)
	if err != nil {
		t.Fatal(err)
	}
	_, err = ParseRunReceipt(strings.NewReader(string(encoded)))
	if err == nil || !strings.Contains(err.Error(), "harness requires schema_version") {
		t.Fatalf("got %v", err)
	}
}

func TestParseRunReceipt_badToolDigest(t *testing.T) {
	f, err := os.Open(testdataPath(t, "invalid/bad_tool_digest.json"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	_, err = ParseRunReceipt(f)
	if err == nil || !strings.Contains(err.Error(), "digest") {
		t.Fatalf("got %v", err)
	}
}
