package kpcodesecurity

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	kpinventory "github.com/DataBoar/keen-platypus/go/kp-inventory"
	"github.com/DataBoar/keen-platypus/go/kpadapter"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_periodicProposalDedupWithHistory(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	history := t.TempDir()

	findings := []kpreceipt.Finding{sampleFindingForRepo(t, root)}
	runSeq := 0
	mkDeps := func() RunDeps {
		seq := runSeq
		runSeq++
		deps := stubDepsWithFindings(t, root, false, findings, seq)
		return deps
	}

	out1 := t.TempDir()
	if _, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out1,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       mkDeps(),
	}); err != nil {
		t.Fatal(err)
	}
	doc1 := readProposalsDoc(t, out1)
	if doc1.CrossRunDedup != crossRunDedupHistory {
		t.Fatalf("run1 dedup %q", doc1.CrossRunDedup)
	}
	if len(doc1.Proposals) != 1 {
		t.Fatalf("run1 proposals %d", len(doc1.Proposals))
	}
	indexRaw, err := os.ReadFile(filepath.Join(history, "index.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	firstLine := indexRaw[:indexOfByte(indexRaw, '\n')]
	var row struct {
		RunID                string   `json:"run_id"`
		ProposedFingerprints []string `json:"proposed_fingerprints"`
	}
	if err := json.Unmarshal(firstLine, &row); err != nil {
		t.Fatal(err)
	}
	if len(row.ProposedFingerprints) != 1 {
		t.Fatalf("index proposed fps %v", row.ProposedFingerprints)
	}

	out2 := t.TempDir()
	if _, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out2,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       mkDeps(),
	}); err != nil {
		t.Fatal(err)
	}
	doc2 := readProposalsDoc(t, out2)
	if len(doc2.Proposals) != 0 {
		t.Fatalf("run2 new proposals %d", len(doc2.Proposals))
	}
	if len(doc2.AlreadyProposed) != 1 {
		t.Fatalf("run2 already_proposed %d", len(doc2.AlreadyProposed))
	}
	if doc2.AlreadyProposed[0].FirstProposedRunID != row.RunID {
		t.Fatalf("first run_id %q want %q", doc2.AlreadyProposed[0].FirstProposedRunID, row.RunID)
	}

	second := sampleFindingForRepo(t, root)
	second.RuleID = "TEST.RULE.TWO"
	second.ToolSeverity = "medium"
	second.Location.Path = "main.go"
	second.Location.StartLine = 2
	second.Location.EndLine = 2
	findings = append(findings, second)
	out3 := t.TempDir()
	if _, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out3,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       mkDeps(),
	}); err != nil {
		t.Fatal(err)
	}
	doc3 := readProposalsDoc(t, out3)
	if len(doc3.Proposals) != 1 {
		t.Fatalf("run3 proposals %d", len(doc3.Proposals))
	}
	if doc3.Proposals[0].RuleID != "TEST.RULE.TWO" {
		t.Fatalf("run3 proposal %q", doc3.Proposals[0].RuleID)
	}
}

func TestRun_corruptedHistoryIndexFailsBeforeProposals(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	history := t.TempDir()
	out1 := t.TempDir()
	if _, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out1,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       stubDepsWithFindings(t, root, false, []kpreceipt.Finding{sampleFindingForRepo(t, root)}, 0),
	}); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(history, "index.jsonl"), []byte("{not-json\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	out2 := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out2,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       stubDepsWithFindings(t, root, false, []kpreceipt.Finding{sampleFindingForRepo(t, root)}, 1),
	})
	if err == nil {
		t.Fatal("expected corrupted index error")
	}
	if _, err := os.Stat(filepath.Join(out2, proposalsFileName)); !os.IsNotExist(err) {
		t.Fatal("proposals.json must not be written when history load fails")
	}
}

func stubDepsWithFindings(t *testing.T, root string, fail bool, findings []kpreceipt.Finding, seq int) RunDeps {
	t.Helper()
	inv := kpinventory.Document{
		SchemaVersion:     "1",
		DigestTreeSignals: strings.Repeat("1", 64),
	}
	plan := []kpinventory.ToolPlanEntry{{
		Adapter:   "semgrep",
		SignalIDs: []string{"lang.go"},
	}}
	cov := kpreceipt.CoverageCompleted
	if fail {
		cov = kpreceipt.CoverageFailed
	}
	runner := &kpadapter.Runner{
		Adapters: map[string]kpadapter.Adapter{
			"semgrep": &stubAdapter{coverage: cov, findings: findings},
		},
		Resolve: testMapResolver{"semgrep": "/bin/semgrep"},
	}
	return RunDeps{
		Inventory: func(string) (kpinventory.Document, error) { return inv, nil },
		Plan:      func(kpinventory.Document) []kpinventory.ToolPlanEntry { return plan },
		Snapshot:  periodicSnapshotFunc(root, seq),
		Runner:    runner,
	}
}

func periodicSnapshotFunc(root string, seq int) func(string, string, string) (kpadapter.Snapshot, error) {
	return func(repoRoot, _, policyDigest string) (kpadapter.Snapshot, error) {
		if repoRoot == "" {
			repoRoot = root
		}
		digest := policyDigest
		if digest == "" {
			digest = testInstrDigest
		}
		snap, err := SnapshotFromGit(repoRoot, "", digest)
		if err != nil {
			return kpadapter.Snapshot{}, err
		}
		snap.Timings.StartedAt = fmt.Sprintf("2026-09-28T12:00:%02dZ", seq)
		snap.Timings.FinishedAt = fmt.Sprintf("2026-09-28T12:00:%02dZ", seq+5)
		return snap, nil
	}
}

func readProposalsDoc(t *testing.T, outDir string) proposalsDocument {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(outDir, proposalsFileName))
	if err != nil {
		t.Fatal(err)
	}
	var doc proposalsDocument
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	return doc
}

func sampleFindingForRepo(t *testing.T, root string) kpreceipt.Finding {
	t.Helper()
	f := sampleFinding()
	head, err := gitHeadSHA(root)
	if err != nil {
		t.Fatal(err)
	}
	f.Location.SnapshotSHA = head
	return f
}

func gitHeadSHA(root string) (string, error) {
	out, err := exec.Command("git", "-C", root, "rev-parse", "HEAD").Output()
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(out)), nil
}

func indexOfByte(b []byte, c byte) int {
	for i, v := range b {
		if v == c {
			return i
		}
	}
	return len(b)
}
