package kpinventory

import "testing"

// A secret can sit in any file, so no inventory result may take gitleaks out of the plan.
func TestPlanTools_gitleaksIsAlwaysPlanned(t *testing.T) {
	cases := map[string]map[string]string{
		"source without manifest": {"conf.py": "x = 1\n"},
		"plain text":              {"notes.txt": "x\n"},
		"no file in the worktree": {},
	}
	for name, files := range cases {
		t.Run(name, func(t *testing.T) {
			doc := inventoryOfFiles(t, files)
			if len(doc.Signals) != 0 {
				t.Fatalf("fixture must have no signal, got %v", doc.Signals)
			}
			entry := findPlan(PlanTools(doc, MissionCodeSecurity), "gitleaks")
			if entry == nil || entry.Coverage == PlanCoverageNotApplicable || !containsString(entry.SignalIDs, wholeTreeSignal) {
				t.Fatalf("gitleaks not planned: %+v", entry)
			}
		})
	}
	doc := inventoryOfFiles(t, map[string]string{"go.mod": "module example.test/x\n"})
	if entry := findPlan(PlanTools(doc, MissionCodeSecurity), "gitleaks"); containsString(entry.SignalIDs, wholeTreeSignal) {
		t.Fatalf("real signals must stay the reason: %v", entry.SignalIDs)
	}
}
