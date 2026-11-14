package kppolicy

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPolicy_gateRequiresThreshold(t *testing.T) {
	_, err := Parse([]byte(`{
		"schema_version": "1",
		"mode": "gate",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json"
	}`))
	if err == nil || !strings.Contains(err.Error(), "gate") {
		t.Fatalf("err %v", err)
	}
}

func TestPolicy_advisoryRejectsThreshold(t *testing.T) {
	_, err := Parse([]byte(`{
		"schema_version": "1",
		"mode": "advisory",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json",
		"gate": { "max_active_findings": 0 }
	}`))
	if err == nil || !strings.Contains(err.Error(), "advisory") {
		t.Fatalf("err %v", err)
	}
}

func TestPolicy_unknownFieldRejected(t *testing.T) {
	_, err := Parse([]byte(`{
		"schema_version": "1",
		"mode": "advisory",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json",
		"extra": true
	}`))
	if err == nil || !strings.Contains(strings.ToLower(err.Error()), "unknown field") {
		t.Fatalf("err %v", err)
	}
}

func TestPolicy_digestStable(t *testing.T) {
	raw := []byte(`{
  "schema_version": "1",
  "mode": "advisory",
  "baseline_path": ".kp/code-security/baseline.json",
  "suppressions_path": ".kp/code-security/suppressions.json"
}
`)
	d1 := DigestOfBytes(raw)
	d2 := DigestOfBytes(raw)
	if d1 != d2 || len(d1) != 64 {
		t.Fatalf("digest %q", d1)
	}
	dir := t.TempDir()
	root := filepath.Join(dir, "repo")
	if err := os.MkdirAll(filepath.Join(root, ".kp", "code-security"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, DefaultRelPath), raw, 0o644); err != nil {
		t.Fatal(err)
	}
	p, err := Load(root)
	if err != nil {
		t.Fatal(err)
	}
	if !p.FromFile || p.InstructionsDigest != d1 {
		t.Fatalf("policy %+v digest %q want %q", p, p.InstructionsDigest, d1)
	}
}

func TestPolicy_defaultAdvisoryWhenMissing(t *testing.T) {
	dir := t.TempDir()
	p, err := Load(filepath.Join(dir, "repo"))
	if err != nil {
		t.Fatal(err)
	}
	if p.Mode != ModeAdvisory {
		t.Fatalf("mode %q", p.Mode)
	}
	if p.FromFile {
		t.Fatal("expected synthetic default")
	}
	if p.Gate != nil {
		t.Fatal("advisory default must not include gate")
	}
}

func TestPolicy_gateWithThreshold(t *testing.T) {
	p, err := Parse([]byte(`{
		"schema_version": "1",
		"mode": "gate",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json",
		"gate": { "max_active_findings": 2 }
	}`))
	if err != nil {
		t.Fatal(err)
	}
	if p.Mode != ModeGate || p.Gate.MaxActiveFindings != 2 {
		t.Fatalf("policy %+v", p)
	}
}

func TestLoad_readsPathsFromFile(t *testing.T) {
	dir := t.TempDir()
	root := filepath.Join(dir, "repo")
	if err := os.MkdirAll(filepath.Join(root, ".kp", "code-security"), 0o755); err != nil {
		t.Fatal(err)
	}
	raw := `{
		"schema_version": "1",
		"mode": "advisory",
		"baseline_path": "custom/baseline.json",
		"suppressions_path": "custom/suppressions.json"
	}`
	if err := os.WriteFile(filepath.Join(root, DefaultRelPath), []byte(raw), 0o644); err != nil {
		t.Fatal(err)
	}
	p, err := Load(root)
	if err != nil {
		t.Fatal(err)
	}
	if p.BaselinePath != "custom/baseline.json" {
		t.Fatalf("baseline %q", p.BaselinePath)
	}
	if !p.FromFile {
		t.Fatal("expected FromFile")
	}
}
