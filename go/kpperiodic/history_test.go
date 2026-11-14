package kpperiodic

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestLoadProposedFingerprints_firstRunWins(t *testing.T) {
	dir := t.TempDir()
	r1 := sampleReceipt("a000000000000000000000000000000000000000", "2026-09-28T10:00:00Z")
	r2 := sampleReceipt("b000000000000000000000000000000000000000", "2026-09-28T11:00:00Z")
	if err := AppendRun(dir, r1, mustMarshal(t, r1), []string{"fp-one", "fp-two"}); err != nil {
		t.Fatal(err)
	}
	if err := AppendRun(dir, r2, mustMarshal(t, r2), []string{"fp-one"}); err != nil {
		t.Fatal(err)
	}
	got, err := LoadProposedFingerprints(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got["fp-one"] != kpreceipt.DeriveRunID(r1) {
		t.Fatalf("fp-one run_id %q", got["fp-one"])
	}
	if got["fp-two"] != kpreceipt.DeriveRunID(r1) {
		t.Fatalf("fp-two run_id %q", got["fp-two"])
	}
}

func TestLoadProposedFingerprints_malformedIndexFails(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, indexFileName), []byte("{bad\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := LoadProposedFingerprints(dir)
	if err == nil {
		t.Fatal("expected error")
	}
}

func TestAppendRun_twoRunsAppendTwoRows(t *testing.T) {
	dir := t.TempDir()
	r1 := sampleReceipt("a000000000000000000000000000000000000000", "2026-09-28T10:00:00Z")
	r2 := sampleReceipt("b000000000000000000000000000000000000000", "2026-09-28T11:00:00Z")
	b1 := mustMarshal(t, r1)
	b2 := mustMarshal(t, r2)
	if err := AppendRun(dir, r1, b1, []string{"fp-a"}); err != nil {
		t.Fatal(err)
	}
	if err := AppendRun(dir, r2, b2, nil); err != nil {
		t.Fatal(err)
	}
	lines := readIndexLines(t, dir)
	if len(lines) != 2 {
		t.Fatalf("rows %d", len(lines))
	}
	if lines[0].RunID == lines[1].RunID {
		t.Fatal("run_id should differ")
	}
	rel := lines[0].Receipt
	if !strings.HasPrefix(rel, historyRelPrefix) {
		t.Fatalf("receipt path %q", rel)
	}
	copyPath := filepath.Join(dir, filepath.FromSlash(rel))
	if _, err := os.Stat(copyPath); err != nil {
		t.Fatal(err)
	}
}

func TestAppendRun_malformedIndexNotRewritten(t *testing.T) {
	dir := t.TempDir()
	indexPath := filepath.Join(dir, indexFileName)
	if err := os.WriteFile(indexPath, []byte("{not json\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	before := mustRead(t, indexPath)
	r := sampleReceipt("c000000000000000000000000000000000000000", "2026-09-28T12:00:00Z")
	err := AppendRun(dir, r, mustMarshal(t, r), nil)
	if err == nil {
		t.Fatal("expected malformed index error")
	}
	after := mustRead(t, indexPath)
	if string(after) != string(before) {
		t.Fatal("index was modified")
	}
}

func sampleReceipt(headSHA, finishedAt string) *kpreceipt.RunReceipt {
	return &kpreceipt.RunReceipt{
		SchemaVersion:      "1.4",
		Surface:            string(kpreceipt.SurfacePeriodic),
		Repo:               "org/repo",
		Mission:            "code-security",
		BaseSHA:            headSHA,
		HeadSHA:            headSHA,
		Scope:              "full",
		InventoryDigest:    strings.Repeat("d", 64),
		Tools:              []kpreceipt.ToolRecord{{Name: "semgrep", Coverage: kpreceipt.CoverageCompleted, Version: "1"}},
		Egress:             kpreceipt.EgressRecord{State: kpreceipt.EgressLocalOnly},
		InstructionsDigest: strings.Repeat("e", 64),
		Timings: kpreceipt.Timings{
			StartedAt:  "2026-09-28T09:00:00Z",
			FinishedAt: finishedAt,
		},
	}
}

func mustMarshal(t *testing.T, r *kpreceipt.RunReceipt) []byte {
	t.Helper()
	b, err := json.MarshalIndent(r, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	return append(b, '\n')
}

func readIndexLines(t *testing.T, dir string) []IndexRow {
	t.Helper()
	raw := mustRead(t, filepath.Join(dir, indexFileName))
	var out []IndexRow
	for _, line := range strings.Split(strings.TrimSpace(string(raw)), "\n") {
		var row IndexRow
		if err := json.Unmarshal([]byte(line), &row); err != nil {
			t.Fatal(err)
		}
		out = append(out, row)
	}
	return out
}

func mustRead(t *testing.T, path string) []byte {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return b
}
