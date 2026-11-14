package main

import (
	"strings"
	"testing"

	tea "github.com/charmbracelet/bubbletea"
)

// Bubble Tea v1.3.10, the version tui/go.mod pins, ships no teatest package.
// This test drives the same keys through Update.
func TestCodeReviewEntryOpensWithoutABinary(t *testing.T) {
	m := initialModel()
	next, _ := m.Update(tea.KeyMsg{Type: tea.KeyDown})
	m = next.(model)
	if m.missionChoice != 1 {
		t.Fatalf("down should highlight code-review: %d", m.missionChoice)
	}
	next, _ = m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	m = next.(model)
	view := m.View()
	if !strings.Contains(view, "escolha a entrada") {
		t.Fatalf("view missing the code-review entry screen:\n%s", view)
	}
	if !strings.Contains(view, "strong PR review") {
		t.Fatalf("view missing the strong PR row:\n%s", view)
	}
	if m.mission != missionCodeReview || !m.missionSelected {
		t.Fatalf("mission: %v selected=%v", m.mission, m.missionSelected)
	}
	if m.reviewEntryConfirmed || m.reviewStarted || m.reconLoading || m.targetSet {
		t.Fatal("code-review entry started a review or a recon")
	}
}
