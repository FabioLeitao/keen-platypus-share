package kppolicy

import (
	"strings"
	"testing"

	kpbaseline "github.com/DataBoar/keen-platypus/go/kp-baseline"
)

func TestPolicy_maxSuppressionDays_default365(t *testing.T) {
	p, err := Parse([]byte(`{
		"schema_version": "1",
		"mode": "advisory",
		"baseline_path": ".kp/code-security/baseline.json",
		"suppressions_path": ".kp/code-security/suppressions.json"
	}`))
	if err != nil {
		t.Fatal(err)
	}
	if p.MaxSuppressionDays != kpbaseline.DefaultMaxSuppressionDays {
		t.Fatalf("got %d", p.MaxSuppressionDays)
	}
}

func TestPolicy_maxSuppressionDays_bounds(t *testing.T) {
	cases := []struct {
		raw string
		ok  bool
	}{
		{`"max_suppression_days": 0`, false},
		{`"max_suppression_days": -1`, false},
		{`"max_suppression_days": 3651`, false},
		{`"max_suppression_days": 1`, true},
		{`"max_suppression_days": 3650`, true},
		{`"max_suppression_days": 180`, true},
	}
	for _, tc := range cases {
		raw := `{
			"schema_version": "1",
			"mode": "advisory",
			"baseline_path": ".kp/code-security/baseline.json",
			"suppressions_path": ".kp/code-security/suppressions.json",
			` + tc.raw + `
		}`
		p, err := Parse([]byte(raw))
		if tc.ok {
			if err != nil {
				t.Fatalf("%s: %v", tc.raw, err)
			}
			if p.MaxSuppressionDays < 1 {
				t.Fatalf("%s: %d", tc.raw, p.MaxSuppressionDays)
			}
		} else if err == nil || !strings.Contains(err.Error(), "max_suppression_days") {
			t.Fatalf("%s: err %v", tc.raw, err)
		}
	}
}

func TestPolicy_defaultSyntheticIncludesCap(t *testing.T) {
	p := Default()
	if p.MaxSuppressionDays != kpbaseline.DefaultMaxSuppressionDays {
		t.Fatalf("%d", p.MaxSuppressionDays)
	}
}
