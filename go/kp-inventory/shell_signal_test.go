package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestDetect_emitsLangShellForShFiles(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	var shell *Signal
	for i := range doc.Signals {
		if doc.Signals[i].ID == "lang.shell" {
			shell = &doc.Signals[i]
			break
		}
	}
	if shell == nil {
		t.Fatal("missing lang.shell signal")
	}
	if !containsString(shell.Paths, "scripts/build.sh") {
		t.Fatalf("lang.shell paths %v", shell.Paths)
	}
}

func TestPlanTools_shellcheckWhenLangShellPresent(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	entry := findPlan(plans, "shellcheck")
	if entry == nil {
		t.Fatal("missing shellcheck plan entry")
	}
	if entry.Coverage == PlanCoverageNotApplicable {
		t.Fatal("shellcheck: expected applicable when lang.shell is present")
	}
	if !containsString(entry.SignalIDs, "lang.shell") {
		t.Fatalf("shellcheck signal_ids %v must include lang.shell", entry.SignalIDs)
	}
}
