package kpinventory

import "testing"

// Without a signal semgrep was not_applicable, and a run could end clean with no SAST at all.
func TestPlanTools_semgrepIsAlwaysPlanned(t *testing.T) {
	for name, files := range map[string]map[string]string{
		"source without manifest": {"conf.py": "x = 1\n"},
		"plain text":              {"notes.txt": "x\n"},
		"no file in the worktree": {},
	} {
		t.Run(name, func(t *testing.T) {
			entry := findPlan(PlanTools(inventoryOfFiles(t, files), MissionCodeSecurity), "semgrep")
			if entry == nil || entry.Coverage == PlanCoverageNotApplicable || !containsString(entry.SignalIDs, wholeTreeSignal) {
				t.Fatalf("semgrep not planned: %+v", entry)
			}
		})
	}
}
