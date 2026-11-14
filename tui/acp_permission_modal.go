package main

import (
	"fmt"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/coder/acp-go-sdk"
)

// acpPermissionOpenMsg is sent when the ACP layer blocks on RequestPermission.
type acpPermissionOpenMsg struct {
	waiter *permissionWaitState
}

// acpPermissionClosedMsg clears the modal after a response was delivered.
type acpPermissionClosedMsg struct{}

func (b *KpACPBridge) waitPermissionCmd() tea.Cmd {
	return func() tea.Msg {
		w, ok := <-b.permissionOutbound
		if !ok {
			return acpPermissionClosedMsg{}
		}
		return acpPermissionOpenMsg{waiter: w}
	}
}

func (b *KpACPBridge) listenSessionUpdateCmd() tea.Cmd {
	return func() tea.Msg {
		msg, ok := <-b.sessionUpdates
		if !ok {
			return nil
		}
		return msg
	}
}

// acpPermissionModel is a Bubbletea sub-model for human permission consent (#164).
type acpPermissionModel struct {
	waiter *permissionWaitState
	cursor int
	width  int
}

func newACPPermissionModel(w *permissionWaitState, width int) acpPermissionModel {
	return acpPermissionModel{waiter: w, width: width}
}

func (m acpPermissionModel) active() bool {
	return m.waiter != nil && len(m.waiter.req.Options) > 0
}

func (m acpPermissionModel) Update(msg tea.Msg) (acpPermissionModel, tea.Cmd) {
	if !m.active() {
		return m, nil
	}
	switch msg := msg.(type) {
	case tea.KeyMsg:
		switch msg.String() {
		case "up", "k":
			if m.cursor > 0 {
				m.cursor--
			}
		case "down", "j":
			if m.cursor < len(m.waiter.req.Options)-1 {
				m.cursor++
			}
		case "enter":
			opt := m.waiter.req.Options[m.cursor]
			m.waiter.respondSelected(opt.OptionId)
			return acpPermissionModel{}, func() tea.Msg { return acpPermissionClosedMsg{} }
		case "esc", "ctrl+c":
			m.waiter.respondCancelled()
			return acpPermissionModel{}, func() tea.Msg { return acpPermissionClosedMsg{} }
		}
	}
	return m, nil
}

func permissionOptionKindLabel(k acp.PermissionOptionKind) string {
	switch k {
	case acp.PermissionOptionKindAllowOnce:
		return "allow_once"
	case acp.PermissionOptionKindAllowAlways:
		return "allow_always"
	case acp.PermissionOptionKindRejectOnce:
		return "reject_once"
	case acp.PermissionOptionKindRejectAlways:
		return "reject_always"
	default:
		return string(k)
	}
}

func (m acpPermissionModel) View() string {
	if !m.active() {
		return ""
	}
	req := m.waiter.req
	title := "(sem título)"
	if req.ToolCall.Title != nil && strings.TrimSpace(*req.ToolCall.Title) != "" {
		title = *req.ToolCall.Title
	}
	var b strings.Builder
	head := lipgloss.NewStyle().Foreground(colWarn).Bold(true).
		Render("Permissão ACP — escolha explícita (Enter confirma · Esc cancela)")
	b.WriteString(head)
	b.WriteString("\n\n")
	b.WriteString(lipgloss.NewStyle().Foreground(colText).Render("Ferramenta: "))
	b.WriteString(title)
	b.WriteString("\n")
	if req.ToolCall.Kind != nil {
		b.WriteString(lipgloss.NewStyle().Foreground(colMuted).Render(
			fmt.Sprintf("Kind: %s\n", *req.ToolCall.Kind)))
	}
	raw := formatRawInput(req.ToolCall.RawInput)
	if raw != "" {
		b.WriteString(lipgloss.NewStyle().Foreground(colMuted).Render(
			"RawInput: " + wrap(raw, m.width-2) + "\n"))
	}
	b.WriteString("\n")
	for i, opt := range req.Options {
		prefix := "  "
		style := lipgloss.NewStyle().Foreground(colText)
		if i == m.cursor {
			prefix = lipgloss.NewStyle().Foreground(colPrimary).Render("▸ ")
			style = lipgloss.NewStyle().Foreground(colPrimary).Bold(true)
		}
		line := fmt.Sprintf("%s (%s)", opt.Name, permissionOptionKindLabel(opt.Kind))
		b.WriteString(prefix)
		b.WriteString(style.Render(line))
		b.WriteString("\n")
	}
	return lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(colBorder).
		Padding(0, 1).Width(m.width).Render(b.String())
}
