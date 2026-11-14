package kpbaseline

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestPlanFreezeRefusesExistingWithoutForce(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "baseline.json")
	if err := os.WriteFile(out, []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	f := sampleFinding("pkg/a.go", 1)
	_, _, err := PlanFreeze(out, false, []kpreceipt.Finding{f}, time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC), nil)
	if !errors.Is(err, ErrBaselineExists) {
		t.Fatalf("expected ErrBaselineExists, got %v", err)
	}
}

func TestPlanFreezeCreatesNewBaseline(t *testing.T) {
	dir := t.TempDir()
	out := filepath.Join(dir, "baseline.json")
	f := sampleFinding("pkg/a.go", 1)
	doc, sum, err := PlanFreeze(out, false, []kpreceipt.Finding{f}, time.Date(2026, 9, 26, 12, 0, 0, 0, time.UTC), nil)
	if err != nil {
		t.Fatal(err)
	}
	if sum.Added != 1 || sum.Total != 1 || sum.Unchanged != 0 {
		t.Fatalf("summary: %+v", sum)
	}
	if len(doc.Findings) != 1 {
		t.Fatal("expected one finding entry")
	}
}
