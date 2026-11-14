package main

import tea "github.com/charmbracelet/bubbletea"

func (m model) handlePhasedRunScrollKeys(msg tea.KeyMsg) (model, bool, tea.Cmd) {
	switch msg.String() {
	case "up", "k":
		if m.reviewRunScroll > 0 {
			m.reviewRunScroll--
		}
		return m, true, nil
	case "down", "j":
		m.reviewRunScroll++
		return m, true, nil
	case "pgup":
		m.reviewRunScroll -= 5
		if m.reviewRunScroll < 0 {
			m.reviewRunScroll = 0
		}
		return m, true, nil
	case "pgdown":
		m.reviewRunScroll += 5
		return m, true, nil
	case "home":
		m.reviewRunScroll = 0
		return m, true, nil
	}
	return m, false, nil
}
