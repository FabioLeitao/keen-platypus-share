package kpreceipt

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"
)

func TestValidateToolName_grammar(t *testing.T) {
	ok := []string{"semgrep", "gitleaks", "osv-scanner", "govulncheck", "shellcheck"}
	for _, n := range ok {
		if err := validateToolName("tools[].name", n); err != nil {
			t.Fatalf("%q: %v", n, err)
		}
	}
	bad := []string{"", "Semgrep", "tool/name", "tool name", "UPPER"}
	for _, n := range bad {
		if err := validateToolName("tools[].name", n); err == nil {
			t.Fatalf("expected reject %q", n)
		}
	}
}

func TestParseRunReceipt_duplicateToolNameCaseInsensitive(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_clean.json"))
	var doc map[string]any
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	tools, _ := doc["tools"].([]any)
	dup := make(map[string]any)
	for k, v := range tools[0].(map[string]any) {
		dup[k] = v
	}
	dup["name"] = "Semgrep"
	doc["tools"] = []any{tools[0], dup}
	out, _ := json.Marshal(doc)
	_, err := ParseRunReceipt(strings.NewReader(string(out)))
	if err == nil {
		t.Fatal("expected duplicate tool rejection")
	}
	if !strings.Contains(err.Error(), "duplicate") && !strings.Contains(err.Error(), "must match") {
		t.Fatalf("got %v", err)
	}
}

func TestToolNamePattern_schemaParity(t *testing.T) {
	dir := repoSchemasDir(t)
	receiptSchema := readSchemaDoc(t, filepath.Join(dir, "kp-run-receipt.v1.schema.json"))
	got := schemaStringPattern(t, receiptSchema, "$defs", "tool_record", "properties", "name")
	if got != toolNamePattern {
		t.Fatalf("tool name pattern drift: got %q want %q", got, toolNamePattern)
	}
}

func TestKpadapterToolNames_matchGrammar(t *testing.T) {
	// Adapter ids emitted in receipts must satisfy tool name grammar.
	names := []string{
		"semgrep", "gitleaks", "govulncheck", "trivy", "antq", "gosec",
		"hadolint", "kics", "zizmor", "osv-scanner", "ruff", "bandit", "shellcheck",
		"grype", "oscap", "lynis",
		"data-boar",
	}
	for _, n := range names {
		if err := validateToolName("adapter", n); err != nil {
			t.Fatalf("kpadapter name %q: %v", n, err)
		}
	}
}
