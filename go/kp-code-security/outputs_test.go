package kpcodesecurity

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestWriteRunOutputs_refusesSymlinkOutDir(t *testing.T) {
	base := t.TempDir()
	victim := filepath.Join(base, "victim.txt")
	if err := os.WriteFile(victim, []byte("SECRET"), 0o644); err != nil {
		t.Fatal(err)
	}
	outLink := filepath.Join(base, "out-link")
	if err := os.Symlink(victim, outLink); err != nil {
		t.Fatal(err)
	}
	receipt := minimalReceiptForOutputs()
	err := WriteRunOutputs(outLink, receipt, OutputOptions{DriverVersion: "test"})
	if err == nil {
		t.Fatal("expected error when --out is a symlink")
	}
	if _, err := os.ReadFile(victim); err != nil {
		t.Fatal(err)
	}
	if string(mustRead(t, victim)) != "SECRET" {
		t.Fatal("victim must be unchanged")
	}
}

func TestWriteRunOutputs_refusesOutExistsNotDirectory(t *testing.T) {
	base := t.TempDir()
	outFile := filepath.Join(base, "not-a-dir")
	if err := os.WriteFile(outFile, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	err := WriteRunOutputs(outFile, minimalReceiptForOutputs(), OutputOptions{DriverVersion: "test"})
	if err == nil {
		t.Fatal("expected error when --out is a regular file")
	}
}

func TestWriteRunOutputs_symlinkReceiptDoesNotFollow(t *testing.T) {
	testSymlinkOutputDoesNotOverwriteVictim(t, receiptFileName)
}

func TestWriteRunOutputs_symlinkReportMDDoesNotFollow(t *testing.T) {
	testSymlinkOutputDoesNotOverwriteVictim(t, reportMDName)
}

func TestWriteRunOutputs_symlinkReportSARIFDoesNotFollow(t *testing.T) {
	testSymlinkOutputDoesNotOverwriteVictim(t, reportSARIFName)
}

func testSymlinkOutputDoesNotOverwriteVictim(t *testing.T, outputName string) {
	t.Helper()
	base := t.TempDir()
	outDir := filepath.Join(base, "out")
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		t.Fatal(err)
	}
	victim := filepath.Join(base, "victim.txt")
	if err := os.WriteFile(victim, []byte("KEEP"), 0o644); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(outDir, outputName)
	if err := os.Symlink(victim, link); err != nil {
		t.Fatal(err)
	}
	receipt := minimalReceiptForOutputs()
	if err := WriteRunOutputs(outDir, receipt, OutputOptions{DriverVersion: "test"}); err != nil {
		t.Fatalf("%s: %v", outputName, err)
	}
	if string(mustRead(t, victim)) != "KEEP" {
		t.Fatalf("%s: symlink write followed target and overwrote victim", outputName)
	}
	info, err := os.Lstat(link)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode()&os.ModeSymlink != 0 {
		t.Fatalf("%s: expected symlink replaced by regular file", outputName)
	}
}

func minimalReceiptForOutputs() *kpreceipt.RunReceipt {
	return &kpreceipt.RunReceipt{
		SchemaVersion: "1.2",
		Repo:          "org/repo",
		Mission:       "code-security",
		BaseSHA:       testHeadSHA,
		HeadSHA:       testHeadSHA,
		Scope:         "full",
		Tools: []kpreceipt.ToolRecord{{
			Name:     "semgrep",
			Coverage: kpreceipt.CoverageCompleted,
			Version:  "1.0.0",
		}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: testInstrDigest,
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-26T12:00:00Z",
			FinishedAt: "2026-09-26T12:00:05Z",
		},
	}
}

func mustRead(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}
