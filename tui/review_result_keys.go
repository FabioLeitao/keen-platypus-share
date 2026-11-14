package main

import tea "github.com/charmbracelet/bubbletea"

func (m model) handlePhasedResultKeys(msg tea.KeyMsg) (model, bool, tea.Cmd) {
	key := msg.String()
	switch m.phasedResult.pane {
	case phasedPaneDetail:
		switch key {
		case "esc":
			m.phasedResult.pane = phasedPaneList
			return m, true, nil
		case "up", "k":
			m.phasedResult.detailScroll--
			return m, true, nil
		case "down", "j":
			m.phasedResult.detailScroll++
			return m, true, nil
		case "pgup":
			m.phasedResult.detailScroll -= 5
			return m, true, nil
		case "pgdown":
			m.phasedResult.detailScroll += 5
			return m, true, nil
		case "home":
			m.phasedResult.detailScroll = 0
			return m, true, nil
		case "end":
			m.phasedResult.detailScroll = 9999
			return m, true, nil
		}
	case phasedPaneLog:
		switch key {
		case "esc":
			m.phasedResult.pane = phasedPaneList
			return m, true, nil
		case "up", "k":
			m.phasedResult.logScroll--
			return m, true, nil
		case "down", "j":
			m.phasedResult.logScroll++
			return m, true, nil
		case "pgup":
			m.phasedResult.logScroll -= 5
			return m, true, nil
		case "pgdown":
			m.phasedResult.logScroll += 5
			return m, true, nil
		case "home":
			m.phasedResult.logScroll = 0
			return m, true, nil
		case "end":
			m.phasedResult.logScroll = 9999
			return m, true, nil
		}
	default:
		switch key {
		case "up", "k":
			if m.phasedResult.cursor > 0 {
				m.phasedResult.cursor--
			}
			return m, true, nil
		case "down", "j":
			if m.phasedResult.cursor < len(m.phasedResult.rows)-1 {
				m.phasedResult.cursor++
			}
			return m, true, nil
		case "enter":
			if len(m.phasedResult.rows) > 0 {
				m.phasedResult.pane = phasedPaneDetail
				m.phasedResult.detailScroll = 0
			}
			return m, true, nil
		case "l":
			m.phasedResult.pane = phasedPaneLog
			m.phasedResult.logScroll = 0
			return m, true, nil
		case "r":
			m.phasedResult.showRefuted = !m.phasedResult.showRefuted
			m.phasedResult.refreshRows()
			return m, true, nil
		}
	}
	return m, false, nil
}
