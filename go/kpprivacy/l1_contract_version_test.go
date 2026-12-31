package kpprivacy

import (
	"strings"
	"testing"
)

// The SDK moved the L1 manifest to 1.1.0 (optional co_columns only) and data-boar emits that
// version. The adapter reads both and still refuses a version nobody reviewed.
func TestFindingsFromL1_contractVersions(t *testing.T) {
	const tail = `","kind":"metadata_manifest","plane":"L1","findings":[{"finding_id":"filesystem#0",` +
		`"pattern":"EMAIL","source_type":"filesystem","location":"a.csv","co_columns":["name"]}]}`
	for _, version := range []string{"1.0.0", "1.1.0"} {
		findings, err := findingsFromL1([]byte(`{"contract_version":"`+version+tail), "/repo", testHeadSHA, nil)
		if err != nil {
			t.Fatalf("contract %s refused: %v", version, err)
		}
		if len(findings) != 1 || findings[0].RuleID != "boar/EMAIL" {
			t.Fatalf("contract %s findings %+v", version, findings)
		}
	}
	for _, version := range []string{"", "1.2.0", "2.0.0", "1.1", "1.1.0-rc1"} {
		_, err := findingsFromL1([]byte(`{"contract_version":"`+version+tail), "/repo", testHeadSHA, nil)
		if err == nil || !strings.Contains(err.Error(), "contract_version") {
			t.Fatalf("contract %q must be refused, got %v", version, err)
		}
	}
}
