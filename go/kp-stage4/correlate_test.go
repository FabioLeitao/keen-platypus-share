package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpfinding"
)

func TestCorrelateGroundedCVEValidatesSchema(t *testing.T) {
	cve, err := os.ReadFile("testdata/cve.txt")
	if err != nil {
		t.Fatal(err)
	}
	vuln, err := os.ReadFile("testdata/vuln.txt")
	if err != nil {
		t.Fatal(err)
	}
	const evidence = "go/kp-stage4/testdata/cve.txt"
	findings, err := correlate(string(cve), string(vuln), evidence, snapshotOf(cve))
	if err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	var grounded *stage4Finding
	for i := range findings {
		f := &findings[i]
		if f.CandidateState != inconclusive {
			t.Fatalf("state %s", f.CandidateState)
		}
		doc, err := json.Marshal(f)
		if err != nil {
			t.Fatal(err)
		}
		if err := kpfinding.Validate(doc, schema); err != nil {
			t.Fatalf("%s: %v", f.RuleID, err)
		}
		if f.RuleID == ruleGrounded {
			grounded = f
		}
		if f.RuleID == ruleLookupOnly {
			t.Fatal("lookup-only finding was not expected")
		}
	}
	if grounded == nil || grounded.Location.StartLine != 2 {
		t.Fatalf("grounded %+v", grounded)
	}
	if !strings.Contains(grounded.CandidateReason, "CVE-2024-6387") {
		t.Fatalf("reason %s", grounded.CandidateReason)
	}
	if !strings.Contains(grounded.CandidateReason, "not confirmed") {
		t.Fatalf("reason confirms exploitability: %s", grounded.CandidateReason)
	}
}

func TestCorrelateLookupOnly(t *testing.T) {
	findings, err := correlate("CVE-2024-6387\n", "nginx banner\n", "go/kp-stage4/testdata/cve.txt", strings.Repeat("cd", 32))
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 || findings[0].RuleID != ruleLookupOnly {
		t.Fatalf("%+v", findings)
	}
}

func TestCorrelateAbsenceIsTheFinding(t *testing.T) {
	findings, err := correlate("nginx returned zero\n", "", "go/kp-stage4/testdata/cve.txt", strings.Repeat("ab", 32))
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 1 || findings[0].RuleID != ruleNoCVE {
		t.Fatalf("%+v", findings)
	}
	doc, err := json.Marshal(findings[0])
	if err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	if err := kpfinding.Validate(doc, schema); err != nil {
		t.Fatal(err)
	}
}

func TestRunRejectsAbsoluteEvidence(t *testing.T) {
	dir := t.TempDir()
	cve := filepath.Join(dir, "cve.txt")
	if err := os.WriteFile(cve, []byte("CVE-2024-6387\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	schema := filepath.Join("..", "..", "schemas", "kp-finding.v1.schema.json")
	if code := run([]string{"--cve", cve, "--evidence", "/tmp/cve.txt", "--schema", schema}); code == 0 {
		t.Fatal("absolute evidence path was accepted")
	}
}
