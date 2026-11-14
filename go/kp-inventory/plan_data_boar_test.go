package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestPlanTools_dataBoarApplicableWhenFixtureSignalsPresent(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "data-fixture"))
	if err != nil {
		t.Fatal(err)
	}
	var dataSignals int
	for _, s := range doc.Signals {
		if s.Category == "data" {
			dataSignals++
		}
	}
	if dataSignals == 0 {
		t.Fatalf("expected data signals, got %v", doc.Signals)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "data-boar")
	if entry == nil {
		t.Fatal("missing data-boar plan entry")
	}
	if entry.Coverage != PlanCoverageNotInstalled {
		t.Fatalf("coverage %q want not_installed placeholder", entry.Coverage)
	}
	if len(entry.SignalIDs) == 0 {
		t.Fatal("expected signal_ids when data fixture present")
	}
	if !containsString(entry.SignalIDs, "data.csv") {
		t.Fatalf("signal_ids %v must include data.csv", entry.SignalIDs)
	}
}

func TestPlanTools_dataBoarNotApplicableOnPureGoFixture(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "data-boar")
	if entry == nil {
		t.Fatal("missing data-boar plan entry")
	}
	if entry.Coverage != PlanCoverageNotApplicable {
		t.Fatalf("data-boar on Go-only tree: coverage %q want not_applicable", entry.Coverage)
	}
	if len(entry.SignalIDs) != 0 {
		t.Fatalf("data-boar: expected no signal_ids, got %v", entry.SignalIDs)
	}
}
