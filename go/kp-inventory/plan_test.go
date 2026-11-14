package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestPlanTools_antqNotApplicableOnGoOnlyFixture(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "antq")
	if entry == nil {
		t.Fatal("missing antq plan entry")
	}
	if entry.Coverage != PlanCoverageNotApplicable {
		t.Fatalf("antq on Go-only tree: coverage %q want not_applicable", entry.Coverage)
	}
	if len(entry.SignalIDs) != 0 {
		t.Fatalf("antq: expected no signal_ids, got %v", entry.SignalIDs)
	}
}

func TestPlanTools_osvScannerWhenLockfileSignalPresent(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "osv-scanner")
	if entry == nil {
		t.Fatal("missing osv-scanner plan entry")
	}
	if entry.Coverage == PlanCoverageNotApplicable {
		t.Fatal("osv-scanner: expected applicable when lockfile.go.sum is present")
	}
	if !containsString(entry.SignalIDs, "lockfile.go.sum") {
		t.Fatalf("osv-scanner signal_ids %v must include lockfile.go.sum", entry.SignalIDs)
	}
}

func findPlan(plans []ToolPlanEntry, adapter string) *ToolPlanEntry {
	for i := range plans {
		if plans[i].Adapter == adapter {
			return &plans[i]
		}
	}
	return nil
}

func containsString(ss []string, want string) bool {
	for _, s := range ss {
		if s == want {
			return true
		}
	}
	return false
}
