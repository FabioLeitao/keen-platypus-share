package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestPlanTools_zizmorWhenGitHubActionsPresent(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "iac-heavy"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "zizmor")
	if entry == nil {
		t.Fatal("missing zizmor plan entry")
	}
	if entry.Coverage == PlanCoverageNotApplicable {
		t.Fatal("zizmor: expected applicable when ci.github_actions is present")
	}
	if !containsString(entry.SignalIDs, "ci.github_actions") {
		t.Fatalf("zizmor signal_ids %v must include ci.github_actions", entry.SignalIDs)
	}
}

func TestPlanTools_zizmorNotApplicableOnGoOnlyFixture(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "zizmor")
	if entry == nil {
		t.Fatal("missing zizmor plan entry")
	}
	if entry.Coverage != PlanCoverageNotApplicable {
		t.Fatalf("zizmor on Go-only tree: coverage %q want not_applicable", entry.Coverage)
	}
	if len(entry.SignalIDs) != 0 {
		t.Fatalf("zizmor: expected no signal_ids, got %v", entry.SignalIDs)
	}
}
