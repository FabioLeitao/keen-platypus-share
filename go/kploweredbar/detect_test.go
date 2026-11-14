package kploweredbar

import "testing"

func TestEnabledIsOptIn(t *testing.T) {
	if Enabled(func(string) string { return "" }) {
		t.Fatal("detector is on by default")
	}
	if !Enabled(func(k string) string {
		if k == "KP_LOWERED_BAR" {
			return "1"
		}
		return ""
	}) {
		t.Fatal("KP_LOWERED_BAR=1 did not enable")
	}
}

func TestScoreboardMatchesFrozenFixtures(t *testing.T) {
	if LabelCriterion == "" {
		t.Fatal("criterion was empty")
	}
	cases := []Labeled{
		{Name: "skip", Want: true, Diff: "+++ b/a_test.go\n+t.Skip(\"later\")\n"},
		{Name: "add", Want: false, Diff: "+++ b/a_test.go\n+func TestNew(t *testing.T) {}\n"},
	}
	rep := Score(cases)
	if rep.LabeledSet != "fixtures-only" {
		t.Fatal(rep.LabeledSet)
	}
	if rep.Hits != 1 || rep.False != 0 || rep.Misses != 0 {
		t.Fatalf("%+v", rep)
	}
}
