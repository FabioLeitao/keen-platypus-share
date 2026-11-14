package kpcodesecurity

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestWriteRunOutputs_aggregateReceiptGoldenUnchanged(t *testing.T) {
	outDir := t.TempDir()
	receipt := minimalReceiptForOutputs()
	want, err := json.MarshalIndent(receipt, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	want = append(want, '\n')

	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	got := mustRead(t, filepath.Join(outDir, receiptFileName))
	if string(got) != string(want) {
		t.Fatalf("aggregate receipt.json changed:\n--- want\n%s\n--- got\n%s", want, got)
	}
}

func TestWriteRunOutputs_moduleReceiptsValidate(t *testing.T) {
	outDir := t.TempDir()
	receipt := receiptWithModulesForTest()
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	runID := kpreceipt.DeriveRunID(receipt)
	modulesDir := filepath.Join(outDir, modulesSubdirName)
	for _, name := range []string{"sast.json", "sca.json"} {
		path := filepath.Join(modulesDir, name)
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		var mod kpreceipt.RunReceipt
		if err := json.Unmarshal(data, &mod); err != nil {
			t.Fatalf("%s unmarshal: %v", name, err)
		}
		if err := kpreceipt.ValidateRunReceipt(&mod); err != nil {
			t.Fatalf("%s validate: %v", name, err)
		}
		if mod.RunID != runID {
			t.Fatalf("%s run_id %q want %q", name, mod.RunID, runID)
		}
		if mod.BaseSHA != receipt.BaseSHA || mod.HeadSHA != receipt.HeadSHA {
			t.Fatalf("%s SHAs mismatch aggregate", name)
		}
	}
}

func TestWriteRunOutputs_moduleReceiptNotInstalledHonestCoverage(t *testing.T) {
	outDir := t.TempDir()
	receipt := minimalReceiptForOutputs()
	receipt.Tools = []kpreceipt.ToolRecord{{
		Name:     "govulncheck",
		Coverage: kpreceipt.CoverageNotInstalled,
	}}
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(outDir, modulesSubdirName, "sca.json")
	data := mustRead(t, path)
	var mod kpreceipt.RunReceipt
	if err := json.Unmarshal(data, &mod); err != nil {
		t.Fatal(err)
	}
	if err := kpreceipt.ValidateRunReceipt(&mod); err != nil {
		t.Fatal(err)
	}
	if len(mod.Tools) != 1 || mod.Tools[0].Coverage != kpreceipt.CoverageNotInstalled {
		t.Fatalf("expected honest not_installed row, got %+v", mod.Tools)
	}
}

func TestWriteModuleReceipt_schemaStays15WithoutNotConfigured(t *testing.T) {
	outDir := t.TempDir()
	receipt := receiptWithModulesForTest()
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	var mod kpreceipt.RunReceipt
	if err := json.Unmarshal(mustRead(t, filepath.Join(outDir, modulesSubdirName, "sast.json")), &mod); err != nil {
		t.Fatal(err)
	}
	if mod.SchemaVersion != "1.5" {
		t.Fatalf("schema %q want 1.5", mod.SchemaVersion)
	}
	agg := mustRead(t, filepath.Join(outDir, receiptFileName))
	if !strings.Contains(string(agg), `"schema_version": "1.4"`) {
		t.Fatalf("aggregate golden schema changed:\n%s", agg)
	}
}

func TestWriteModuleReceipt_notConfiguredEmits16(t *testing.T) {
	outDir := t.TempDir()
	receipt := receiptWithModulesForTest()
	receipt.Tools[0].Coverage = kpreceipt.CoverageNotConfigured
	receipt.Tools[0].Version = ""
	receipt.Tools[0].CoverageReason = "pass --offline-bundle"
	receipt.RunID = kpreceipt.DeriveRunID(receipt)
	receipt.SchemaVersion = kpreceipt.SchemaVersionForContent(receipt)
	if receipt.SchemaVersion != "1.6" {
		t.Fatalf("aggregate schema %q", receipt.SchemaVersion)
	}
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	var mod kpreceipt.RunReceipt
	if err := json.Unmarshal(mustRead(t, filepath.Join(outDir, modulesSubdirName, "sast.json")), &mod); err != nil {
		t.Fatal(err)
	}
	if mod.SchemaVersion != "1.6" {
		t.Fatalf("module schema %q", mod.SchemaVersion)
	}
	if err := kpreceipt.ValidateRunReceipt(&mod); err != nil {
		t.Fatal(err)
	}
	low := *receipt
	low.SchemaVersion = "1.5"
	if err := kpreceipt.ValidateRunReceipt(&low); err == nil {
		t.Fatal("expected 1.5 with not_configured to be invalid")
	}
}

func TestWriteRunOutputs_symlinkModuleReceiptDoesNotFollow(t *testing.T) {
	base := t.TempDir()
	outDir := filepath.Join(base, "out")
	modulesDir := filepath.Join(outDir, modulesSubdirName)
	if err := os.MkdirAll(modulesDir, 0o755); err != nil {
		t.Fatal(err)
	}
	victim := filepath.Join(base, "victim.txt")
	if err := os.WriteFile(victim, []byte("KEEP"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(modulesDir, "sast.json")
	if err := os.Symlink(victim, link); err != nil {
		t.Fatal(err)
	}
	receipt := minimalReceiptForOutputs()
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatal(err)
	}
	if string(mustRead(t, victim)) != "KEEP" {
		t.Fatal("symlink write followed target")
	}
}

func receiptWithModulesForTest() *kpreceipt.RunReceipt {
	r := minimalReceiptForOutputs()
	r.SchemaVersion = "1.4"
	r.Tools = []kpreceipt.ToolRecord{
		{Name: "semgrep", Coverage: kpreceipt.CoverageCompleted, Version: "1.0.0", Module: "sast"},
		{Name: "osv-scanner", Coverage: kpreceipt.CoverageNotInstalled, Module: "sca"},
	}
	return r
}
