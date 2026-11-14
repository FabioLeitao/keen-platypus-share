package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestPlanTools_goAdaptersOnGoFixture(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	for _, name := range []string{"govulncheck", "gosec"} {
		entry := findPlan(plans, name)
		if entry == nil {
			t.Fatalf("missing %s plan entry", name)
		}
		if entry.Coverage == PlanCoverageNotApplicable {
			t.Fatalf("%s: expected applicable on Go fixture", name)
		}
		if !containsString(entry.SignalIDs, "lang.go") {
			t.Fatalf("%s signal_ids %v", name, entry.SignalIDs)
		}
	}
}

func TestPlanTools_iacAdaptersOnIacHeavyFixture(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "iac-heavy"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	hadolint := findPlan(plans, "hadolint")
	if hadolint == nil || hadolint.Coverage == PlanCoverageNotApplicable {
		t.Fatal("hadolint should be applicable on iac-heavy")
	}
	if !containsString(hadolint.SignalIDs, "iac.dockerfile") {
		t.Fatalf("hadolint signals %v", hadolint.SignalIDs)
	}
	for _, name := range []string{"kics", "trivy"} {
		entry := findPlan(plans, name)
		if entry == nil || entry.Coverage == PlanCoverageNotApplicable {
			t.Fatalf("%s should be applicable on iac-heavy", name)
		}
		if len(entry.SignalIDs) == 0 {
			t.Fatalf("%s: expected iac signal_ids", name)
		}
	}
}
