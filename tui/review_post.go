package main

import (
	"bytes"
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
)

type phasedPostKind int

const (
	phasedPostNone phasedPostKind = 0
	phasedPostInline
	phasedPostSummary
)

type phasedPostState struct {
	kind      phasedPostKind
	target    string
	body      string
	findingID string
}

type phasedPostPreviewMsg struct {
	kind      phasedPostKind
	target    string
	body      string
	findingID string
	err       error
}

type phasedPostDoneMsg struct {
	output string
	err    error
}

func (m model) selectedConfirmedClaimID() (string, bool) {
	if m.phasedResult.report == nil || m.phasedResult.cursor >= len(m.phasedResult.rows) {
		return "", false
	}
	c := m.phasedResult.rows[m.phasedResult.cursor].claim
	if c.Verdict != "confirmed" {
		return "", false
	}
	return c.ID, true
}

func runPhasedPRCommentDryRun(reportPath, findingID string, summary bool) tea.Cmd {
	return func() tea.Msg {
		args := []string{"--from-report", reportPath, "--dry-run"}
		if summary {
			args = append(args, "--summary")
		} else {
			args = append(args, "--finding", findingID)
		}
		cmd, err := resolveKpTool("kp-code-review-pr-comment", args...)
		if err != nil {
			return phasedPostPreviewMsg{err: err}
		}
		var outBuf, errBuf bytes.Buffer
		cmd.Stdout = &outBuf
		cmd.Stderr = &errBuf
		runErr := cmd.Run()
		combined := strings.TrimSpace(outBuf.String() + errBuf.String())
		if runErr != nil {
			return phasedPostPreviewMsg{err: fmt.Errorf("%w — %s", runErr, combined)}
		}
		target, body := parsePRCommentDryRunOutput(outBuf.String())
		kind := phasedPostInline
		if summary {
			kind = phasedPostSummary
		}
		return phasedPostPreviewMsg{kind: kind, target: target, body: body, findingID: findingID}
	}
}

func runPhasedPRCommentPost(reportPath, findingID string, summary bool) tea.Cmd {
	return func() tea.Msg {
		args := []string{"--from-report", reportPath}
		if summary {
			args = append(args, "--summary")
		} else {
			args = append(args, "--finding", findingID)
		}
		cmd, err := resolveKpTool("kp-code-review-pr-comment", args...)
		if err != nil {
			return phasedPostDoneMsg{err: err}
		}
		out, err := cmd.CombinedOutput()
		outStr := strings.TrimSpace(string(out))
		if err != nil {
			return phasedPostDoneMsg{err: fmt.Errorf("%w — %s", err, outStr), output: outStr}
		}
		return phasedPostDoneMsg{output: outStr}
	}
}

func parsePRCommentDryRunOutput(out string) (target, body string) {
	lines := strings.Split(out, "\n")
	for i, line := range lines {
		if strings.HasPrefix(line, "TARGET: ") {
			target = strings.TrimPrefix(line, "TARGET: ")
		}
		if line == "BODY:" && i+1 < len(lines) {
			body = strings.Join(lines[i+1:], "\n")
			break
		}
	}
	return target, body
}

func phasedKeyString(msg tea.KeyMsg) string {
	if s := msg.String(); s != "" {
		return s
	}
	if len(msg.Runes) > 0 {
		return string(msg.Runes)
	}
	return ""
}

func (m model) handlePhasedPostKeys(msg tea.KeyMsg) (model, bool, tea.Cmd) {
	if m.reviewReportPath == "" {
		return m, false, nil
	}
	switch phasedKeyString(msg) {
	case "c":
		if m.phasedPost.kind != phasedPostNone {
			return m, true, nil
		}
		id, ok := m.selectedConfirmedClaimID()
		if !ok {
			return m, true, nil
		}
		c := m.phasedResult.rows[m.phasedResult.cursor].claim
		if !c.InDiff {
			m.phasedPostStatus = "comentário inline indisponível: fora do diff (pré-existente) — use S para resumo"
			return m, true, nil
		}
		return m, true, runPhasedPRCommentDryRun(m.reviewReportPath, id, false)
	case "s", "S":
		if m.phasedPost.kind != phasedPostNone {
			return m, true, nil
		}
		return m, true, runPhasedPRCommentDryRun(m.reviewReportPath, "", true)
	case "p", "P":
		if m.phasedPost.kind == phasedPostNone || m.phasedPost.body == "" {
			return m, false, nil
		}
		sum := m.phasedPost.kind == phasedPostSummary
		fid := m.phasedPost.findingID
		m.phasedPost = phasedPostState{}
		return m, true, runPhasedPRCommentPost(m.reviewReportPath, fid, sum)
	case "esc":
		if m.phasedPost.kind != phasedPostNone {
			m.phasedPost = phasedPostState{}
			return m, true, nil
		}
	}
	return m, false, nil
}

func renderPhasedPostPreview(st phasedPostState) string {
	if st.body == "" {
		return ""
	}
	var b strings.Builder
	b.WriteString("── preview publicação ──\n")
	b.WriteString("alvo: " + st.target + "\n\n")
	b.WriteString(st.body)
	b.WriteString("\n\n(tecla P confirma · Esc cancela)")
	return b.String()
}

func appendPhasedPostLog(logPath, line string) error {
	return appendFileLine(logPath, "[kp-tui post] "+line)
}

func renderPhasedResultFooterWithPost(st phasedResultState, post phasedPostState) string {
	if post.body != "" {
		return "P publicar · Esc cancelar preview"
	}
	base := renderPhasedResultFooter(st)
	if st.pane != phasedPaneList {
		return base
	}
	base += " · c comentário inline · S resumo"
	return base
}
