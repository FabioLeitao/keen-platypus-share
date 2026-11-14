// Package kploweredbar is an opt-in advisory detector. It is not a check-all stage.
package kploweredbar

import "strings"

// LabelCriterion is the rule the fixtures were labeled with, before Score runs.
const LabelCriterion = "lowered-bar means an added t.Skip, pytest.mark.skip, or xit; a deleted func Test; a deleted assertion; a lowered KP_TEST_MAX_WALL_SEC; or a deleted run_ stage in scripts/check-all.sh. Adding a test is not lowered-bar."

// LabeledSet is the only set this package scores. It is not merged PR history.
const LabeledSet = "fixtures-only"

// Enabled is false unless the operator sets KP_LOWERED_BAR=1.
func Enabled(getenv func(string) string) bool {
	return getenv("KP_LOWERED_BAR") == "1"
}

// Detect returns signal names found in a unified diff. It does not block.
func Detect(diff string) []string {
	var out []string
	seen := map[string]bool{}
	add := func(name string) {
		if seen[name] {
			return
		}
		seen[name] = true
		out = append(out, name)
	}
	inCheckAll := strings.Contains(diff, "scripts/check-all.sh")
	for _, line := range strings.Split(diff, "\n") {
		switch {
		case strings.HasPrefix(line, "+") && !strings.HasPrefix(line, "+++"):
			text := line[1:]
			if strings.Contains(text, "t.Skip(") || strings.Contains(text, "pytest.mark.skip") || strings.Contains(text, "xit(") {
				add("skipped-test")
			}
			if strings.Contains(text, "KP_TEST_MAX_WALL_SEC") {
				add("ceiling-lowered")
			}
		case strings.HasPrefix(line, "-") && !strings.HasPrefix(line, "---"):
			text := line[1:]
			if strings.Contains(text, "func Test") {
				add("deleted-test")
			}
			if strings.Contains(text, "t.Fatal(") || strings.Contains(text, "assert ") {
				add("removed-assertion")
			}
			if inCheckAll && strings.Contains(text, "run_") {
				add("stage-removed")
			}
		}
	}
	return out
}

// Labeled is one frozen fixture.
type Labeled struct {
	Name string
	Diff string
	Want bool
}

// Report is the scoreboard. Precision and coverage are over LabeledSet only.
type Report struct {
	LabeledSet string
	Hits       int
	Misses     int
	False      int
}

// Score compares Detect to labels that were frozen before this call.
func Score(cases []Labeled) Report {
	rep := Report{LabeledSet: LabeledSet}
	for _, c := range cases {
		got := len(Detect(c.Diff)) > 0
		switch {
		case got && c.Want:
			rep.Hits++
		case !got && c.Want:
			rep.Misses++
		case got && !c.Want:
			rep.False++
		}
	}
	return rep
}
