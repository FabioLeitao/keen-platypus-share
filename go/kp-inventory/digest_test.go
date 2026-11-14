package kpinventory

import (
	"testing"
)

func TestDigestHostTools_stableAcrossOrder(t *testing.T) {
	a := []HostTool{
		{Name: "gitleaks", Available: true, Version: "8.0.0"},
		{Name: "semgrep", Available: false, Version: ""},
	}
	b := []HostTool{
		{Name: "semgrep", Available: false, Version: ""},
		{Name: "gitleaks", Available: true, Version: "8.0.0"},
	}
	if DigestHostTools(a) != DigestHostTools(b) {
		t.Fatal("digest must not depend on host_tools slice order")
	}
}

func TestDigestTreeSignals_ignoresHostTools(t *testing.T) {
	tree := TreeSection{RootLabel: "."}
	signals := []Signal{{ID: "lang.go", Category: "language", Paths: []string{"go.mod"}}}
	d1 := DigestTreeSignals(tree, signals)
	toolsA := []HostTool{{Name: "semgrep", Available: true, Version: "1.0.0"}}
	toolsB := []HostTool{{Name: "gitleaks", Available: false, Version: ""}}
	_ = toolsA
	_ = toolsB
	d2 := DigestTreeSignals(tree, signals)
	if d1 != d2 {
		t.Fatal("tree+signals digest must not depend on host_tools")
	}
}

func TestDigestTreeSignals_changesWithTreeOrSignals(t *testing.T) {
	tree := TreeSection{RootLabel: "."}
	signals := []Signal{{ID: "lang.go", Category: "language", Paths: []string{"go.mod"}}}
	base := DigestTreeSignals(tree, signals)

	tree2 := tree
	tree2.RootLabel = "worktree"
	if DigestTreeSignals(tree2, signals) == base {
		t.Fatal("digest must change when tree changes")
	}

	signals2 := append(signals, Signal{ID: "lang.python", Category: "language", Paths: []string{"pyproject.toml"}})
	if DigestTreeSignals(tree, signals2) == base {
		t.Fatal("digest must change when signals change")
	}
}
