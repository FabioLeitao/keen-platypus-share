package kpacp

import (
	"context"
	"errors"
	"strings"
	"sync"

	"github.com/coder/acp-go-sdk"
)

var errNotSupported = errors.New("not supported by this KP client")

// ToolNote is one tool call the agent announced during a turn.
type ToolNote struct {
	Kind   string `json:"kind"`
	Title  string `json:"title"`
	Status string `json:"status,omitempty"`
}

// Denial is a permission request the policy refused.
type Denial struct {
	Kind   string `json:"kind"`
	Title  string `json:"title"`
	Reason string `json:"reason"`
}

// PermissionPolicy decides a permission request without a human (batch use).
type PermissionPolicy func(req acp.RequestPermissionRequest) (allow bool, reason string)

// ReadOnlyPolicy allows only tool calls that read, search or think. Everything else
// (edit, execute, fetch, elevation, unknown kinds) is refused: with no human present a
// request that needs consent fails closed, it is never approved by default.
func ReadOnlyPolicy(req acp.RequestPermissionRequest) (bool, string) {
	if req.ToolCall.Kind == nil {
		return false, "unknown tool kind"
	}
	switch *req.ToolCall.Kind {
	case acp.ToolKindRead, acp.ToolKindSearch, acp.ToolKindThink:
		return true, ""
	}
	return false, "kind " + string(*req.ToolCall.Kind) + " needs consent and no human is present"
}

// Collector is an acp.Client for batch use: it gathers the agent's answer text and tool
// notes per session and answers permission requests with a policy.
type Collector struct {
	Policy PermissionPolicy

	mu     sync.Mutex
	text   map[acp.SessionId]*strings.Builder
	lastID map[acp.SessionId]string
	tools  map[acp.SessionId][]ToolNote
	denied map[acp.SessionId][]Denial
}

var _ acp.Client = (*Collector)(nil)

// NewCollector returns a Collector; a nil policy means ReadOnlyPolicy.
func NewCollector(policy PermissionPolicy) *Collector {
	if policy == nil {
		policy = ReadOnlyPolicy
	}
	return &Collector{
		Policy: policy,
		text:   map[acp.SessionId]*strings.Builder{},
		lastID: map[acp.SessionId]string{},
		tools:  map[acp.SessionId][]ToolNote{},
		denied: map[acp.SessionId][]Denial{},
	}
}

// Take returns what the session produced since the last Take and resets it.
func (c *Collector) Take(session acp.SessionId) (string, []ToolNote, []Denial) {
	c.mu.Lock()
	defer c.mu.Unlock()
	var out string
	if b, ok := c.text[session]; ok {
		out = b.String()
	}
	tools, denied := c.tools[session], c.denied[session]
	delete(c.text, session)
	delete(c.lastID, session)
	delete(c.tools, session)
	delete(c.denied, session)
	return out, tools, denied
}

func (c *Collector) RequestPermission(_ context.Context, req acp.RequestPermissionRequest) (acp.RequestPermissionResponse, error) {
	allow, reason := c.Policy(req)
	kind, title := "", ""
	if req.ToolCall.Kind != nil {
		kind = string(*req.ToolCall.Kind)
	}
	if req.ToolCall.Title != nil {
		title = *req.ToolCall.Title
	}
	if allow {
		// allow_once only: an "always" grant would persist and leak into later sessions
		for _, o := range req.Options {
			if o.Kind == acp.PermissionOptionKindAllowOnce {
				return selected(o.OptionId), nil
			}
		}
		allow, reason = false, "no allow_once option offered"
	}
	c.mu.Lock()
	c.denied[req.SessionId] = append(c.denied[req.SessionId], Denial{Kind: kind, Title: title, Reason: reason})
	c.mu.Unlock()
	for _, o := range req.Options {
		if o.Kind == acp.PermissionOptionKindRejectOnce {
			return selected(o.OptionId), nil
		}
	}
	return acp.RequestPermissionResponse{Outcome: acp.RequestPermissionOutcome{
		Cancelled: &acp.RequestPermissionOutcomeCancelled{},
	}}, nil
}

func selected(id acp.PermissionOptionId) acp.RequestPermissionResponse {
	return acp.RequestPermissionResponse{Outcome: acp.RequestPermissionOutcome{
		Selected: &acp.RequestPermissionOutcomeSelected{OptionId: id},
	}}
}

func (c *Collector) SessionUpdate(_ context.Context, n acp.SessionNotification) error {
	u := n.Update
	c.mu.Lock()
	defer c.mu.Unlock()
	switch {
	case u.AgentMessageChunk != nil && u.AgentMessageChunk.Content.Text != nil:
		b, ok := c.text[n.SessionId]
		if !ok {
			b = &strings.Builder{}
			c.text[n.SessionId] = b
		}
		// a new agent message (other messageId) starts on its own line, so text an agent
		// says before a tool call is never glued to the line of its final answer
		if id := u.AgentMessageChunk.MessageId; id != nil {
			if last, seen := c.lastID[n.SessionId]; seen && last != *id && b.Len() > 0 &&
				!strings.HasSuffix(b.String(), "\n") {
				b.WriteString("\n")
			}
			c.lastID[n.SessionId] = *id
		}
		b.WriteString(u.AgentMessageChunk.Content.Text.Text)
	case u.ToolCall != nil:
		kind := ""
		if u.ToolCall.Kind != "" {
			kind = string(u.ToolCall.Kind)
		}
		c.tools[n.SessionId] = append(c.tools[n.SessionId], ToolNote{
			Kind: kind, Title: u.ToolCall.Title, Status: string(u.ToolCall.Status),
		})
	}
	return nil
}

func (c *Collector) ReadTextFile(context.Context, acp.ReadTextFileRequest) (acp.ReadTextFileResponse, error) {
	return acp.ReadTextFileResponse{}, errNotSupported
}
func (c *Collector) WriteTextFile(context.Context, acp.WriteTextFileRequest) (acp.WriteTextFileResponse, error) {
	return acp.WriteTextFileResponse{}, errNotSupported
}
func (c *Collector) CreateTerminal(context.Context, acp.CreateTerminalRequest) (acp.CreateTerminalResponse, error) {
	return acp.CreateTerminalResponse{}, errNotSupported
}
func (c *Collector) KillTerminal(context.Context, acp.KillTerminalRequest) (acp.KillTerminalResponse, error) {
	return acp.KillTerminalResponse{}, errNotSupported
}
func (c *Collector) ReleaseTerminal(context.Context, acp.ReleaseTerminalRequest) (acp.ReleaseTerminalResponse, error) {
	return acp.ReleaseTerminalResponse{}, errNotSupported
}
func (c *Collector) TerminalOutput(context.Context, acp.TerminalOutputRequest) (acp.TerminalOutputResponse, error) {
	return acp.TerminalOutputResponse{}, errNotSupported
}
func (c *Collector) WaitForTerminalExit(context.Context, acp.WaitForTerminalExitRequest) (acp.WaitForTerminalExitResponse, error) {
	return acp.WaitForTerminalExitResponse{}, errNotSupported
}
