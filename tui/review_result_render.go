package main

import (
	"fmt"
	"strings"

	"github.com/DataBoar/keen-platypus/go/kpreview"
	"github.com/charmbracelet/lipgloss"
)

type phasedResultPane int

const (
	phasedPaneList   phasedResultPane = 0
	phasedPaneDetail phasedResultPane = 1
	phasedPaneLog    phasedResultPane = 2
)

type phasedResultState struct {
	report       *kpreview.PhasedReviewReport
	rows         []phasedListRow
	cursor       int
	showRefuted  bool
	pane         phasedResultPane
	logText      string
	streamErr    error
	parseErr     error
	elapsed      string
	detailScroll int
	logScroll    int
}

func newPhasedResultState(report *kpreview.PhasedReviewReport, logText string, streamErr, parseErr error, elapsed string) phasedResultState {
	st := phasedResultState{
		report:    report,
		logText:   logText,
		streamErr: streamErr,
		parseErr:  parseErr,
		elapsed:   elapsed,
		pane:      phasedPaneList,
	}
	st.rows = buildPhasedListRows(report, st.showRefuted)
	return st
}

func (s *phasedResultState) refreshRows() {
	s.rows = buildPhasedListRows(s.report, s.showRefuted)
	if s.cursor >= len(s.rows) {
		s.cursor = len(s.rows) - 1
	}
	if s.cursor < 0 {
		s.cursor = 0
	}
}

func renderPhasedResultView(s phasedResultState, width int, noColor bool) string {
	_, badgeText := computePhasedBadge(s.report, s.streamErr, s.parseErr)
	badge := renderPhasedBadge(badgeText, noColor)
	counters := phasedCountersLine(s.report, s.elapsed)
	var b strings.Builder
	b.WriteString(badge)
	b.WriteString("\n")
	b.WriteString(counters)
	b.WriteString("\n\n")
	switch s.pane {
	case phasedPaneDetail:
		if s.cursor < len(s.rows) {
			b.WriteString("── detalhe ──\n")
			body := formatPhasedDetailBody(s.rows[s.cursor].claim)
			b.WriteString(scrollTextWindow(body, s.detailScroll, 12))
		}
	case phasedPaneLog:
		b.WriteString("── log bruto (l) ──\n")
		b.WriteString(scrollTextWindow(s.logText, s.logScroll, 14))
	default:
		b.WriteString(renderPhasedList(s, width, noColor))
		if !s.showRefuted && s.report != nil && s.report.Counters.Refuted > 0 {
			b.WriteString(fmt.Sprintf("\n(%d refutadas ocultas — tecla r)\n", s.report.Counters.Refuted))
		}
	}
	b.WriteString("\n")
	b.WriteString(renderPhasedResultFooter(s))
	return b.String()
}

func renderPhasedBadge(text string, noColor bool) string {
	if noColor {
		return "[[ " + text + " ]]"
	}
	style := lipgloss.NewStyle().Bold(true).Foreground(colText)
	switch {
	case strings.HasPrefix(text, "ACHADOS"):
		style = style.Foreground(colWarn)
	case text == "LIMPO":
		style = style.Foreground(colSuccess)
	case text == "SEM VEREDITO":
		style = style.Foreground(colWarn)
	case text == "ERRO":
		style = style.Foreground(colWarn)
	}
	return style.Render("■ " + text)
}

func renderPhasedList(s phasedResultState, width int, noColor bool) string {
	if len(s.rows) == 0 {
		return "(nenhuma alegação na lista)"
	}
	var b strings.Builder
	for i, row := range s.rows {
		prefix := "  "
		if i == s.cursor {
			prefix = "▸ "
		}
		c := row.claim
		chip := severityChipPT(c.Severity, noColor)
		loc := c.File + ":" + c.Line
		tag := diffTagPT(c.InDiff)
		line := fmt.Sprintf("%s%s %s", prefix, chip, loc)
		if tag != "" {
			line += " · " + tag
		}
		line += " — " + oneLineClaim(c.Claim, 72)
		b.WriteString(line)
		b.WriteString("\n")
	}
	return b.String()
}

func renderPhasedResultFooter(s phasedResultState) string {
	switch s.pane {
	case phasedPaneDetail:
		return "↑↓ rolar · Esc lista · q sair"
	case phasedPaneLog:
		return "↑↓ rolar · Esc lista · q sair"
	default:
		return "↑↓ seleção · Enter detalhe · r refutadas · l log · q sair"
	}
}

func scrollTextWindow(text string, offset int, height int) string {
	lines := strings.Split(strings.TrimRight(text, "\n"), "\n")
	if offset < 0 {
		offset = 0
	}
	if offset >= len(lines) {
		offset = len(lines) - 1
	}
	if offset < 0 {
		offset = 0
	}
	end := offset + height
	if end > len(lines) {
		end = len(lines)
	}
	return strings.Join(lines[offset:end], "\n")
}
