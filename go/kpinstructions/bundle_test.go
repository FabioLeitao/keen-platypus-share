package kpinstructions

import (
	"testing"

	"github.com/DataBoar/keen-platypus/go/kppolicy"
)

func TestBundle_Digest_stable(t *testing.T) {
	b := Bundle{
		AgentsMD:       []byte("agents\n"),
		MatrixTemplate: []byte("{}"),
		RepoPolicy:     []byte(kppolicy.AbsentPolicyMarker),
		OperatorFlags:  OperatorFlags{Scope: "diff"},
	}
	d1 := b.Digest()
	d2 := b.Digest()
	if d1 != d2 || len(d1) != 64 {
		t.Fatalf("digest %q", d1)
	}
}

func TestBundle_Digest_memberChange(t *testing.T) {
	base := Bundle{
		AgentsMD:       []byte("agents\n"),
		MatrixTemplate: []byte("{}"),
		RepoPolicy:     []byte(kppolicy.AbsentPolicyMarker),
	}
	other := base
	other.AgentsMD = []byte("agents-v2\n")
	if base.Digest() == other.Digest() {
		t.Fatal("agents change must alter digest")
	}
}

func TestBundle_Digest_absentPolicySentinel(t *testing.T) {
	b := Bundle{
		AgentsMD:       []byte(AgentsMDAbsent),
		MatrixTemplate: []byte(MatrixCodeSecurityPrePR),
		RepoPolicy:     []byte(kppolicy.AbsentPolicyMarker),
	}
	if b.Digest() == "" {
		t.Fatal("expected digest")
	}
}

func TestCanonicalOperatorFlagsJSON_orderIndependent(t *testing.T) {
	a := OperatorFlags{BaseRef: "main", ValidateCandidates: true}
	b := OperatorFlags{ValidateCandidates: true, BaseRef: "main"}
	ja, err := CanonicalOperatorFlagsJSON(a)
	if err != nil {
		t.Fatal(err)
	}
	jb, err := CanonicalOperatorFlagsJSON(b)
	if err != nil {
		t.Fatal(err)
	}
	if string(ja) != string(jb) {
		t.Fatalf("%s vs %s", ja, jb)
	}
	ba := Bundle{AgentsMD: []byte("a"), MatrixTemplate: []byte("m"), RepoPolicy: []byte("p"), OperatorFlags: a}
	bb := Bundle{AgentsMD: []byte("a"), MatrixTemplate: []byte("m"), RepoPolicy: []byte("p"), OperatorFlags: b}
	if ba.Digest() != bb.Digest() {
		t.Fatal("flag field order must not change digest")
	}
}
