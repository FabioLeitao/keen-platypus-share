package kpreceipt

import (
	"strings"
	"testing"
)

func TestInvisibleCharacters_rejectedInIdentifier(t *testing.T) {
	invis := []string{
		"a\u200bb",
		"a\u2060b",
		"a\ufeffb",
		"a\u00adb",
		"a\ufe0fb",
		"a\u180eb",
		"a\ue0001b",
	}
	for _, inj := range invis {
		if err := checkIdentifierText("rule_id", inj); err == nil {
			t.Fatalf("expected reject identifier %q", inj)
		}
	}
}

func TestInvisibleCharacters_rejectedInLocationPath(t *testing.T) {
	invis := []string{
		"go/a\u200bb.go",
		"go/a\ufeffb.go",
	}
	for _, inj := range invis {
		if err := checkLocationPathText("location.path", inj); err == nil {
			t.Fatalf("expected reject path %q", inj)
		}
	}
}

func TestLocationPath_acceptsAccentedRepoFileName(t *testing.T) {
	p := "docs/ção/arquivo.go"
	if err := checkLocationPathText("location.path", p); err != nil {
		t.Fatal(err)
	}
	if err := validateRepoRelativeLocationPath(p); err != nil {
		t.Fatal(err)
	}
}

func TestIdentifier_rejectsAccentedLetters(t *testing.T) {
	if err := checkIdentifierText("repo", "ação"); err == nil {
		t.Fatal("identifier class is printable ASCII only")
	}
}

func TestToolVersion_acceptsSpaces(t *testing.T) {
	if err := checkIdentifierText("tools[].version", "ruff 0.6.9"); err != nil {
		t.Fatal(err)
	}
}

func TestParseRunReceipt_rejectsInvisibleInRuleID(t *testing.T) {
	raw := readFile(t, testdataPath(t, "receipt_with_findings.json"))
	mut := strings.Replace(string(raw), `"rule_id": "python.lang.security.audit.insecure-hash-algorithm"`, `"rule_id": "python.lang.security.audit.insecure-hash-algorithm\u200b"`, 1)
	_, err := ParseRunReceipt(strings.NewReader(mut))
	if err == nil {
		t.Fatal("expected invisible rejection")
	}
}
