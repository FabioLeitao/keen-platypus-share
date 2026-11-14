package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"

	"github.com/coder/acp-go-sdk"
)

// ZeroACPConn holds a live `zero acp` subprocess and the client-side ACP connection.
type ZeroACPConn struct {
	Cmd    *exec.Cmd
	Conn   *acp.ClientSideConnection
	Client *kpACPClient
	Bridge *KpACPBridge
}

// ConnectZeroACP spawns `zero acp` (KP_ZERO_ACP_BIN, default "zero") and runs Initialize.
func ConnectZeroACP(ctx context.Context, bridge *KpACPBridge) (*ZeroACPConn, error) {
	if bridge == nil {
		bridge = NewKpACPBridge()
	}
	cmd, err := resolveKpToolContext(ctx, "zero", "acp")
	if err != nil {
		return nil, err
	}
	bin := cmd.Path
	cmd.Stderr = os.Stderr
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, fmt.Errorf("zero acp stdin: %w", err)
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, fmt.Errorf("zero acp stdout: %w", err)
	}
	if err := cmd.Start(); err != nil {
		return nil, fmt.Errorf("start %q acp: %w", bin, err)
	}

	client := NewKpACPClient(bridge)
	conn := acp.NewClientSideConnection(client, stdin, stdout)

	_, err = conn.Initialize(ctx, acp.InitializeRequest{
		ProtocolVersion:    acp.ProtocolVersionNumber,
		ClientCapabilities: kpACPClientCapabilities(),
	})
	if err != nil {
		_ = cmd.Process.Kill()
		return nil, fmt.Errorf("acp initialize: %w", err)
	}

	return &ZeroACPConn{
		Cmd:    cmd,
		Conn:   conn,
		Client: client,
		Bridge: bridge,
	}, nil
}

func (z *ZeroACPConn) NewSession(ctx context.Context, cwd string) (acp.NewSessionResponse, error) {
	if cwd == "" {
		wd, err := os.Getwd()
		if err != nil {
			cwd = "."
		} else {
			cwd = wd
		}
	}
	cwd, _ = filepath.Abs(cwd)
	return z.Conn.NewSession(ctx, acp.NewSessionRequest{
		Cwd:        cwd,
		McpServers: []acp.McpServer{},
	})
}

func (z *ZeroACPConn) Prompt(ctx context.Context, sessionID acp.SessionId, text string) (acp.PromptResponse, error) {
	return z.Conn.Prompt(ctx, acp.PromptRequest{
		SessionId: sessionID,
		Prompt:    []acp.ContentBlock{acp.TextBlock(text)},
	})
}

func (z *ZeroACPConn) Close() error {
	if z.Cmd != nil && z.Cmd.Process != nil {
		_ = z.Cmd.Process.Kill()
	}
	return nil
}
