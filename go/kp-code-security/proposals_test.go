package kpcodesecurity

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestProposalsFromClassification_baselineFingerprintNotProposed(t *testing.T) {
	f := sampleFinding()
	fp, err := kpbaseline.FingerprintFinding(f)
	if err != nil {
		t.Fatal(err)
	}
	base := &kpbaseline.BaselineFile{
		SchemaVersion: "1",
		Mission:       "code-security",
		UpdatedAt:     "2026-09-28T00:00:00Z",
		Findings:      []kpbaseline.BaselineEntry{{Fingerprint: fp, RuleID: f.RuleID, Tool: f.Tool, Path: f.Location.Path}},
	}
	clock := kpbaseline.FixedClock{T: time.Date(2026, 9, 28, 12, 0, 0, 0, time.UTC)}
	class, err := kpbaseline.Classify([]kpreceipt.Finding{f}, base, nil, clock, kpbaseline.ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	proposals := proposalsFromClassification(class)
	if len(proposals) != 0 {
		t.Fatalf("expected no proposals, got %d", len(proposals))
	}
}

func TestProposalsFromClassification_expiredSuppressionResurfaces(t *testing.T) {
	f := sampleFinding()
	fp, err := kpbaseline.FingerprintFinding(f)
	if err != nil {
		t.Fatal(err)
	}
	sup := &kpbaseline.SuppressionsFile{
		SchemaVersion: "1",
		Suppressions: []kpbaseline.SuppressionEntry{{
			Fingerprint: fp,
			Reason:      "noise",
			Owner:       "ops",
			ExpiresAt:   "2026-09-01T00:00:00Z",
		}},
	}
	clock := kpbaseline.FixedClock{T: time.Date(2026, 9, 28, 12, 0, 0, 0, time.UTC)}
	class, err := kpbaseline.Classify([]kpreceipt.Finding{f}, nil, sup, clock, kpbaseline.ClassifyConfig{})
	if err != nil {
		t.Fatal(err)
	}
	proposals := proposalsFromClassification(class)
	if len(proposals) != 1 {
		t.Fatalf("proposals %d", len(proposals))
	}
}

func TestRun_nonPeriodicSkipsProposalsFile(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	out := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:   root,
		OutDir: out,
		Policy: kppolicy.Default(),
		Deps:   stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(out, proposalsFileName)); !os.IsNotExist(err) {
		t.Fatal("proposals.json must not exist for pre-pr run")
	}
}

func TestRun_periodicWritesProposals(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	out := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:    root,
		OutDir:  out,
		Surface: kpreceipt.SurfacePeriodic,
		Policy:  kppolicy.Default(),
		Deps:    stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(filepath.Join(out, proposalsFileName))
	if err != nil {
		t.Fatal(err)
	}
	var doc proposalsDocument
	if err := json.Unmarshal(raw, &doc); err != nil {
		t.Fatal(err)
	}
	if doc.CrossRunDedup != crossRunDedupNone {
		t.Fatalf("cross_run_dedup %q", doc.CrossRunDedup)
	}
	if len(doc.Proposals) != 1 {
		t.Fatalf("proposals %d", len(doc.Proposals))
	}
}

func writeMinimalGoRoot(t *testing.T, root string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(root, "main.go"), []byte("package main\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	initGitRepo(t, root)
}

func sampleFinding() kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         "TEST.RULE",
		Tool:           "semgrep",
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        "main.go",
			StartLine:   1,
			EndLine:     1,
			SnapshotSHA: testHeadSHA,
		},
	}
}
