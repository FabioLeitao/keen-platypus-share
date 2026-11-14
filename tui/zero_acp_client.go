package main

import (
	"context"
	"errors"
	"fmt"
	"os"

	"github.com/coder/acp-go-sdk"
)

var errKPACPNotSupported = errors.New("not supported by KP client")

// KpACPBridge coordinates blocking permission waits (ACP goroutine) with the
// Bubbletea Update loop via channels — see acp_permission_modal.go.
type KpACPBridge struct {
	permissionOutbound chan *permissionWaitState
	sessionUpdates     chan ACPSessionUpdateMsg
}

func NewKpACPBridge() *KpACPBridge {
	return &KpACPBridge{
		permissionOutbound: make(chan *permissionWaitState),
		sessionUpdates:     make(chan ACPSessionUpdateMsg, 256),
	}
}

type permissionWaitState struct {
	req    acp.RequestPermissionRequest
	respCh chan acp.RequestPermissionResponse
}

func (p *permissionWaitState) deliver(resp acp.RequestPermissionResponse) {
	select {
	case p.respCh <- resp:
	default:
	}
}

func (p *permissionWaitState) respondSelected(id acp.PermissionOptionId) {
	p.deliver(acp.RequestPermissionResponse{
		Outcome: acp.RequestPermissionOutcome{
			Selected: &acp.RequestPermissionOutcomeSelected{OptionId: id},
		},
	})
}

func (p *permissionWaitState) respondCancelled() {
	p.deliver(acp.RequestPermissionResponse{
		Outcome: acp.RequestPermissionOutcome{
			Cancelled: &acp.RequestPermissionOutcomeCancelled{},
		},
	})
}

// kpACPClient implements acp.Client for Keen Platypus TUI (issue #164).
type kpACPClient struct {
	bridge *KpACPBridge
}

var _ acp.Client = (*kpACPClient)(nil)

func NewKpACPClient(bridge *KpACPBridge) *kpACPClient {
	if bridge == nil {
		bridge = NewKpACPBridge()
	}
	return &kpACPClient{bridge: bridge}
}

func permissionCancelledResponse() acp.RequestPermissionResponse {
	return acp.RequestPermissionResponse{
		Outcome: acp.RequestPermissionOutcome{
			Cancelled: &acp.RequestPermissionOutcomeCancelled{},
		},
	}
}

func (c *kpACPClient) RequestPermission(ctx context.Context, params acp.RequestPermissionRequest) (acp.RequestPermissionResponse, error) {
	if len(params.Options) == 0 {
		return permissionCancelledResponse(), nil
	}
	st := &permissionWaitState{
		req:    params,
		respCh: make(chan acp.RequestPermissionResponse, 1),
	}
	select {
	case c.bridge.permissionOutbound <- st:
	case <-ctx.Done():
		return permissionCancelledResponse(), nil
	}
	select {
	case resp := <-st.respCh:
		return resp, nil
	case <-ctx.Done():
		return permissionCancelledResponse(), nil
	}
}

func (c *kpACPClient) SessionUpdate(ctx context.Context, params acp.SessionNotification) error {
	msg := sessionNotificationToMsg(params)
	if msg.Kind == "" {
		return nil
	}
	select {
	case c.bridge.sessionUpdates <- msg:
	default:
	}
	return nil
}

func sessionNotificationToMsg(n acp.SessionNotification) ACPSessionUpdateMsg {
	u := n.Update
	switch {
	case u.AgentMessageChunk != nil && u.AgentMessageChunk.Content.Text != nil:
		return ACPSessionUpdateMsg{
			Kind:      "agent_message_chunk",
			Text:      u.AgentMessageChunk.Content.Text.Text,
			SessionID: string(n.SessionId),
		}
	case u.ToolCall != nil:
		return ACPSessionUpdateMsg{
			Kind:       "tool_call",
			Title:      u.ToolCall.Title,
			Status:     string(u.ToolCall.Status),
			SessionID:  string(n.SessionId),
			ToolCallID: string(u.ToolCall.ToolCallId),
		}
	case u.ToolCallUpdate != nil:
		title := ""
		if u.ToolCallUpdate.Title != nil {
			title = *u.ToolCallUpdate.Title
		}
		status := ""
		if u.ToolCallUpdate.Status != nil {
			status = string(*u.ToolCallUpdate.Status)
		}
		return ACPSessionUpdateMsg{
			Kind:       "tool_call_update",
			Title:      title,
			Status:     status,
			SessionID:  string(n.SessionId),
			ToolCallID: string(u.ToolCallUpdate.ToolCallId),
		}
	default:
		return ACPSessionUpdateMsg{}
	}
}

func (c *kpACPClient) ReadTextFile(context.Context, acp.ReadTextFileRequest) (acp.ReadTextFileResponse, error) {
	return acp.ReadTextFileResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) WriteTextFile(context.Context, acp.WriteTextFileRequest) (acp.WriteTextFileResponse, error) {
	return acp.WriteTextFileResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) CreateTerminal(context.Context, acp.CreateTerminalRequest) (acp.CreateTerminalResponse, error) {
	return acp.CreateTerminalResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) KillTerminal(context.Context, acp.KillTerminalRequest) (acp.KillTerminalResponse, error) {
	return acp.KillTerminalResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) ReleaseTerminal(context.Context, acp.ReleaseTerminalRequest) (acp.ReleaseTerminalResponse, error) {
	return acp.ReleaseTerminalResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) TerminalOutput(context.Context, acp.TerminalOutputRequest) (acp.TerminalOutputResponse, error) {
	return acp.TerminalOutputResponse{}, errKPACPNotSupported
}

func (c *kpACPClient) WaitForTerminalExit(context.Context, acp.WaitForTerminalExitRequest) (acp.WaitForTerminalExitResponse, error) {
	return acp.WaitForTerminalExitResponse{}, errKPACPNotSupported
}

// ACPSessionUpdateMsg is forwarded to the TUI via tea.Msg (non-blocking producer).
type ACPSessionUpdateMsg struct {
	Kind       string
	Text       string
	Title      string
	Status     string
	ToolCallID string
	SessionID  string
}

func kpZeroACPBin() string {
	if v := os.Getenv("KP_ZERO_ACP_BIN"); v != "" {
		return v
	}
	return "zero"
}

func kpACPClientCapabilities() acp.ClientCapabilities {
	return acp.ClientCapabilities{
		Fs: acp.FileSystemCapabilities{
			ReadTextFile:  false,
			WriteTextFile: false,
		},
		Terminal: false,
	}
}

func formatRawInput(raw any) string {
	if raw == nil {
		return ""
	}
	return fmt.Sprint(raw)
}
