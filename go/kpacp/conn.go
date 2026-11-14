// Package kpacp is the Keen Platypus side of the Agent Client Protocol (ACP, the open
// JSON-RPC-over-stdio standard at agentclientprotocol.com). It spawns an ACP agent (the
// harness: `zero acp` today, any ACP server tomorrow) and drives sessions over its stdio.
//
// One implementation for every KP client: the TUI supplies an acp.Client that asks a human,
// kp-acp (batch review) supplies a Collector with a read-only policy. The protocol plumbing
// (spawn, initialize, session, prompt, cancel) lives here once and is never duplicated.
package kpacp

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"github.com/coder/acp-go-sdk"
)

// AgentSpec says how to start the ACP agent.
type AgentSpec struct {
	Argv   []string     // e.g. {"zero", "acp"}; Argv[0] is resolved through PATH
	Env    []string     // KEY=VALUE, appended to the current environment
	Dir    string       // working directory of the agent process ("" = inherit)
	Stderr io.Writer    // agent diagnostics (nil = os.Stderr)
	Logger *slog.Logger // SDK connection log (nil = warnings and above on os.Stderr)
}

// Conn is a live agent process plus the client side of its ACP connection.
type Conn struct {
	Cmd   *exec.Cmd
	RPC   *acp.ClientSideConnection
	Init  acp.InitializeResponse
	stdin io.WriteCloser
}

// Dial starts the agent and runs the ACP initialize handshake. client answers the agent's
// requests (permissions, updates); caps advertises what this client can do for the agent.
func Dial(ctx context.Context, spec AgentSpec, client acp.Client, caps acp.ClientCapabilities) (*Conn, error) {
	if len(spec.Argv) == 0 {
		return nil, errors.New("kpacp: empty agent command")
	}
	path, err := exec.LookPath(spec.Argv[0])
	if err != nil {
		return nil, fmt.Errorf("kpacp: agent %q not found in PATH: %w", spec.Argv[0], err)
	}
	cmd := exec.Command(path, spec.Argv[1:]...) //#nosec G204 -- ACP transport exec of KP harness cmd (KP_HARNESS_CMD); argv KP-built
	cmd.Env = append(os.Environ(), spec.Env...)
	cmd.Dir = spec.Dir
	if spec.Stderr != nil {
		cmd.Stderr = spec.Stderr
	} else {
		cmd.Stderr = os.Stderr
	}
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, fmt.Errorf("kpacp: agent stdin: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, fmt.Errorf("kpacp: agent stdout: %w", err)
	}
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("kpacp: start %q: %w", path, err)
	}
	rpc := acp.NewClientSideConnection(client, stdin, stdout)
	if spec.Logger != nil {
		rpc.SetLogger(spec.Logger)
	} else {
		rpc.SetLogger(slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelWarn})))
	}
	init, err := rpc.Initialize(ctx, acp.InitializeRequest{
		ProtocolVersion:    acp.ProtocolVersionNumber,
		ClientCapabilities: caps,
	})
	if err != nil {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		return nil, fmt.Errorf("kpacp: initialize: %w", err)
	}
	return &Conn{Cmd: cmd, RPC: rpc, Init: init, stdin: stdin}, nil
}

// NewSession opens a conversation whose tools run in cwd.
func (c *Conn) NewSession(ctx context.Context, cwd string) (acp.NewSessionResponse, error) {
	if cwd == "" {
		wd, err := os.Getwd()
		if err != nil {
			wd = "."
		}
		cwd = wd
	}
	abs, err := filepath.Abs(cwd)
	if err != nil {
		abs = cwd
	}
	return c.RPC.NewSession(ctx, acp.NewSessionRequest{Cwd: abs, McpServers: []acp.McpServer{}})
}

// SetMode switches the permission mode of a session ("plan" = read-only in zero).
func (c *Conn) SetMode(ctx context.Context, session acp.SessionId, mode string) error {
	_, err := c.RPC.SetSessionMode(ctx, acp.SetSessionModeRequest{SessionId: session, ModeId: acp.SessionModeId(mode)})
	return err
}

// SetConfig sets one select-type session option (for example configId "model").
func (c *Conn) SetConfig(ctx context.Context, session acp.SessionId, configID, value string) error {
	_, err := c.RPC.SetSessionConfigOption(ctx, acp.SetSessionConfigOptionRequest{
		ValueId: &acp.SetSessionConfigOptionValueId{
			SessionId: session,
			ConfigId:  acp.SessionConfigId(configID),
			Value:     acp.SessionConfigValueId(value),
		},
	})
	return err
}

// Prompt sends one user turn and blocks until the agent finishes it.
func (c *Conn) Prompt(ctx context.Context, session acp.SessionId, text string) (acp.PromptResponse, error) {
	return c.RPC.Prompt(ctx, acp.PromptRequest{
		SessionId: session,
		Prompt:    []acp.ContentBlock{acp.TextBlock(text)},
	})
}

// Cancel asks the agent to stop the running turn of a session.
func (c *Conn) Cancel(ctx context.Context, session acp.SessionId) {
	_ = c.RPC.Cancel(ctx, acp.CancelNotification{SessionId: session})
}

// Close ends the agent process: a short grace period after closing its stdin, then a kill.
func (c *Conn) Close() error {
	if c == nil || c.Cmd == nil || c.Cmd.Process == nil {
		return nil
	}
	if c.stdin != nil {
		_ = c.stdin.Close() // a well-behaved agent exits when its stdin closes
	}
	done := make(chan error, 1)
	go func() { done <- c.Cmd.Wait() }()
	select {
	case <-done:
	case <-time.After(1500 * time.Millisecond):
		_ = c.Cmd.Process.Kill()
		<-done
	}
	return nil
}
