package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_historyDirAppendsIndex(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	history := t.TempDir()
	out := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out,
		HistoryDir: history,
		Policy:     kppolicy.Default(),
		Deps:       stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	index := filepath.Join(history, "index.jsonl")
	raw, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), "run_id") {
		t.Fatalf("index %q", raw)
	}
}

func TestRun_periodicWithHistory(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	history := t.TempDir()
	out := t.TempDir()
	_, err := Run(context.Background(), RunOptions{
		Root:       root,
		OutDir:     out,
		HistoryDir: history,
		Surface:    kpreceipt.SurfacePeriodic,
		Policy:     kppolicy.Default(),
		Deps:       stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(out, proposalsFileName)); err != nil {
		t.Fatal(err)
	}
}
