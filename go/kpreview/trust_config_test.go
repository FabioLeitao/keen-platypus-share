package kpreview

import (
	"strings"
	"testing"
)

func TestTrustConfigGuardFindings_kpConfigChanged(t *testing.T) {
	prep := BaseDiffPrep{
		OK:      true,
		BaseSHA: strings.Repeat("a", 40),
		HeadSHA: strings.Repeat("b", 40),
		ChangedFiles: []ChangedFile{
			{Status: "modified", Filename: ".kp/code-security/suppressions.json"},
		},
	}
	findings := TrustConfigGuardFindings(prep)
	if len(findings) != 1 {
		t.Fatalf("got %d %+v", len(findings), findings)
	}
	if findings[0].RuleID != "kp/kp-config-changed" {
		t.Fatalf("rule %q", findings[0].RuleID)
	}
}
