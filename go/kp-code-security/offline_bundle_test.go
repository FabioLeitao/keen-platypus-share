package kpcodesecurity

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestRun_offlineBundle_setsSnapshotAges(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	out := t.TempDir()
	bundle := offlineFixtureBundle(t)
	res, err := Run(context.Background(), RunOptions{
		Root:          root,
		OutDir:        out,
		OfflineBundle: bundle,
		Policy:        defaultPolicy(t),
		Deps:          stubDeps(t, false),
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Receipt.SnapshotAges) != 2 {
		t.Fatalf("snapshot_ages %d", len(res.Receipt.SnapshotAges))
	}
	if err := kpreceipt.ValidateRunReceipt(res.Receipt); err != nil {
		t.Fatal(err)
	}
}

func TestRun_offlineBundle_badBundleFailsBeforeScan(t *testing.T) {
	root := t.TempDir()
	writeMinimalGoRoot(t, root)
	out := t.TempDir()
	bad := t.TempDir()
	if err := os.WriteFile(filepath.Join(bad, "metadata.json"), []byte("{"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := Run(context.Background(), RunOptions{
		Root:          root,
		OutDir:        out,
		OfflineBundle: bad,
		Policy:        defaultPolicy(t),
		Deps:          stubDeps(t, false),
	})
	if err == nil {
		t.Fatal("expected bundle error")
	}
	if _, statErr := os.Stat(filepath.Join(out, receiptFileName)); statErr == nil {
		t.Fatal("must not write receipt on bad bundle")
	}
}

func offlineFixtureBundle(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("caller")
	}
	return filepath.Join(filepath.Dir(file), "..", "kpoffline", "testdata", "bundle", "v1")
}

func defaultPolicy(t *testing.T) kppolicy.Policy {
	t.Helper()
	return kppolicy.Default()
}
