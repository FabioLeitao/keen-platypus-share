package kpinventory

import (
	"path/filepath"
	"testing"
)

func TestPlanTools_grypeFollowsLockfile(t *testing.T) {
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	entry := findPlan(PlanTools(doc, MissionCodeSecurity), "grype")
	if entry == nil {
		t.Fatal("missing grype")
	}
	if !containsString(entry.SignalIDs, "lockfile.go.sum") {
		t.Fatalf("signal_ids %v", entry.SignalIDs)
	}
}

func TestPlanTools_hostPostureOffByDefault(t *testing.T) {
	t.Setenv("KP_HOST_POSTURE", "")
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	for _, name := range []string{"oscap", "lynis"} {
		entry := findPlan(plans, name)
		if entry == nil {
			t.Fatalf("missing %s", name)
		}
		if entry.Coverage != PlanCoverageNotApplicable || len(entry.SignalIDs) != 0 {
			t.Fatalf("%s coverage %s ids %v", name, entry.Coverage, entry.SignalIDs)
		}
	}
}

func TestPlanTools_hostPostureOptIn(t *testing.T) {
	t.Setenv("KP_HOST_POSTURE", "1")
	doc, err := Inventory(filepath.Join("testdata", "repos", "go"))
	if err != nil {
		t.Fatal(err)
	}
	plans := PlanTools(doc, MissionCodeSecurity)
	for _, name := range []string{"oscap", "lynis"} {
		entry := findPlan(plans, name)
		if entry == nil || !containsString(entry.SignalIDs, "host.posture") {
			t.Fatalf("%s ids %v", name, entry)
		}
	}
}
