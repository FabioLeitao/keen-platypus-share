package main

import (
	"os"
	"strings"
	"testing"
)

// #452: skillLoadMarker e o título da skill mudam juntos. O marcador é o começo do título, até o
// travessão, e segue o rótulo azul do ADR-0009 (emenda de 2026-10-09).
func TestSkillLoadMarker_452_MatchesSkillTitle(t *testing.T) {
	raw, err := os.ReadFile("../../skills/security-recon/SKILL.md")
	if err != nil {
		t.Fatal(err)
	}
	title := ""
	for _, line := range strings.Split(string(raw), "\n") {
		if strings.HasPrefix(line, "# ") {
			title = strings.TrimPrefix(line, "# ")
			break
		}
	}
	got, _, _ := strings.Cut(title, " — ")
	if got != skillLoadMarker {
		t.Fatalf("título da skill = %q, skillLoadMarker = %q", got, skillLoadMarker)
	}
	if skillLoadMarker != "Security Recon (blue-team)" {
		t.Fatalf("skillLoadMarker = %q, want o rótulo azul do ADR-0009", skillLoadMarker)
	}
}
