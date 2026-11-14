package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/coder/acp-go-sdk"
)

func TestKpACPClientPermissionBlocksUntilHuman(t *testing.T) {
	bridge := NewKpACPBridge()
	client := NewKpACPClient(bridge)
	ctx := context.Background()

	done := make(chan acp.RequestPermissionResponse, 1)
	go func() {
		resp, err := client.RequestPermission(ctx, acp.RequestPermissionRequest{
			SessionId: "sess-test",
			ToolCall:  acp.ToolCallUpdate{ToolCallId: "call-1", Title: strPtr("network egress")},
			Options: []acp.PermissionOption{
				{OptionId: "allow-once", Name: "Allow once", Kind: acp.PermissionOptionKindAllowOnce},
				{OptionId: "reject-once", Name: "Reject", Kind: acp.PermissionOptionKindRejectOnce},
			},
		})
		if err != nil {
			t.Errorf("RequestPermission: %v", err)
			return
		}
		done <- resp
	}()

	var waiter *permissionWaitState
	select {
	case waiter = <-bridge.permissionOutbound:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for permission outbound")
	}
	if waiter == nil {
		t.Fatal("nil waiter")
	}

	select {
	case <-done:
		t.Fatal("RequestPermission returned before human response")
	default:
	}

	waiter.respondSelected("reject-once")

	select {
	case resp := <-done:
		if resp.Outcome.Selected == nil || resp.Outcome.Selected.OptionId != "reject-once" {
			t.Fatalf("unexpected outcome: %+v", resp.Outcome)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for permission response")
	}
}

func TestKpACPClientPermissionCancelledOnContext(t *testing.T) {
	bridge := NewKpACPBridge()
	client := NewKpACPClient(bridge)
	ctx, cancel := context.WithCancel(context.Background())

	go func() {
		time.Sleep(50 * time.Millisecond)
		cancel()
	}()

	resp, err := client.RequestPermission(ctx, acp.RequestPermissionRequest{
		SessionId: "sess-test",
		ToolCall:  acp.ToolCallUpdate{ToolCallId: "call-1"},
		Options: []acp.PermissionOption{
			{OptionId: "allow-once", Name: "Allow once", Kind: acp.PermissionOptionKindAllowOnce},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if resp.Outcome.Cancelled == nil {
		t.Fatalf("expected cancelled outcome, got %+v", resp.Outcome)
	}
}

func TestParsePermissionModalSelection(t *testing.T) {
	waiter := &permissionWaitState{
		req: acp.RequestPermissionRequest{
			Options: []acp.PermissionOption{
				{OptionId: "a", Name: "Allow", Kind: acp.PermissionOptionKindAllowOnce},
				{OptionId: "b", Name: "Reject", Kind: acp.PermissionOptionKindRejectOnce},
			},
		},
		respCh: make(chan acp.RequestPermissionResponse, 1),
	}
	m := newACPPermissionModel(waiter, 60)
	m, _ = m.Update(tea.KeyMsg{Type: tea.KeyDown})
	m, cmd := m.Update(tea.KeyMsg{Type: tea.KeyEnter})
	if cmd != nil {
		_ = cmd()
	}
	select {
	case resp := <-waiter.respCh:
		if resp.Outcome.Selected == nil || resp.Outcome.Selected.OptionId != "b" {
			t.Fatalf("expected option b, got %+v", resp.Outcome)
		}
	default:
		t.Fatal("expected response on channel")
	}
}

// zeroACPTestClient is for integration tests only — deterministic permission answers
// are forbidden on production kpACPClient (#164).
type zeroACPTestClient struct {
	permissionHits atomic.Int32
}

var _ acp.Client = (*zeroACPTestClient)(nil)

func (c *zeroACPTestClient) RequestPermission(_ context.Context, p acp.RequestPermissionRequest) (acp.RequestPermissionResponse, error) {
	c.permissionHits.Add(1)
	id := pickTestPermissionOption(p)
	if id == "" {
		return acp.RequestPermissionResponse{
			Outcome: acp.RequestPermissionOutcome{Cancelled: &acp.RequestPermissionOutcomeCancelled{}},
		}, nil
	}
	return acp.RequestPermissionResponse{
		Outcome: acp.RequestPermissionOutcome{
			Selected: &acp.RequestPermissionOutcomeSelected{OptionId: id},
		},
	}, nil
}

func pickTestPermissionOption(p acp.RequestPermissionRequest) acp.PermissionOptionId {
	for _, opt := range p.Options {
		if opt.Kind == acp.PermissionOptionKindAllowOnce {
			return opt.OptionId
		}
	}
	for _, opt := range p.Options {
		if opt.Kind == acp.PermissionOptionKindRejectOnce {
			return opt.OptionId
		}
	}
	if len(p.Options) > 0 {
		return p.Options[0].OptionId
	}
	return ""
}

func (c *zeroACPTestClient) SessionUpdate(context.Context, acp.SessionNotification) error {
	return nil
}

func (c *zeroACPTestClient) ReadTextFile(context.Context, acp.ReadTextFileRequest) (acp.ReadTextFileResponse, error) {
	return acp.ReadTextFileResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) WriteTextFile(context.Context, acp.WriteTextFileRequest) (acp.WriteTextFileResponse, error) {
	return acp.WriteTextFileResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) CreateTerminal(context.Context, acp.CreateTerminalRequest) (acp.CreateTerminalResponse, error) {
	return acp.CreateTerminalResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) KillTerminal(context.Context, acp.KillTerminalRequest) (acp.KillTerminalResponse, error) {
	return acp.KillTerminalResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) ReleaseTerminal(context.Context, acp.ReleaseTerminalRequest) (acp.ReleaseTerminalResponse, error) {
	return acp.ReleaseTerminalResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) TerminalOutput(context.Context, acp.TerminalOutputRequest) (acp.TerminalOutputResponse, error) {
	return acp.TerminalOutputResponse{}, errKPACPNotSupported
}
func (c *zeroACPTestClient) WaitForTerminalExit(context.Context, acp.WaitForTerminalExitRequest) (acp.WaitForTerminalExitResponse, error) {
	return acp.WaitForTerminalExitResponse{}, errKPACPNotSupported
}

func connectZeroACPTestClient(ctx context.Context, client acp.Client) (*acp.ClientSideConnection, *exec.Cmd, error) {
	bin := kpZeroACPBin()
	if _, err := exec.LookPath(bin); err != nil {
		return nil, nil, err
	}
	cmd := exec.CommandContext(ctx, bin, "acp")
	cmd.Stderr = os.Stderr
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return nil, nil, err
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return nil, nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, nil, err
	}
	conn := acp.NewClientSideConnection(client, stdin, stdout)
	_, err = conn.Initialize(ctx, acp.InitializeRequest{
		ProtocolVersion:    acp.ProtocolVersionNumber,
		ClientCapabilities: kpACPClientCapabilities(),
	})
	if err != nil {
		_ = cmd.Process.Kill()
		return nil, nil, err
	}
	return conn, cmd, nil
}

func TestZeroACPIntegrationRequestPermission(t *testing.T) {
	if os.Getenv("KP_TEST_ZERO_ACP") != "1" {
		t.Skip("set KP_TEST_ZERO_ACP=1 to call zero and a model")
	}
	if testing.Short() {
		t.Skip("integration test")
	}
	ctx := context.Background()
	testClient := &zeroACPTestClient{}
	conn, cmd, err := connectZeroACPTestClient(ctx, testClient)
	if err != nil {
		if errors.Is(err, exec.ErrNotFound) {
			t.Skip("zero not on PATH")
		}
		t.Skipf("zero acp unavailable: %v", err)
	}
	defer func() {
		if cmd.Process != nil {
			_ = cmd.Process.Kill()
		}
	}()

	sess, err := conn.NewSession(ctx, acp.NewSessionRequest{
		Cwd:        mustTestCwd(t),
		McpServers: []acp.McpServer{},
	})
	if err != nil {
		t.Fatalf("NewSession: %v", err)
	}

	prompts := []string{
		"Use any tool that requires network egress to fetch the HTTP headers from https://example.com and reply with the status code only.",
		"Run a shell command that curls https://example.com — request additional network permission if needed.",
		"Execute: curl -sI https://example.com",
	}
	var promptErr error
	for _, p := range prompts {
		_, promptErr = conn.Prompt(ctx, acp.PromptRequest{
			SessionId: sess.SessionId,
			Prompt:    []acp.ContentBlock{acp.TextBlock(p)},
		})
		if promptErr == nil && testClient.permissionHits.Load() > 0 {
			break
		}
	}
	if testClient.permissionHits.Load() < 1 {
		if zeroACPLocalModelUnreachable(promptErr) {
			t.Skipf("local model backend unreachable (#217): %v", promptErr)
		}
		if promptErr != nil {
			t.Fatalf("prompt failed without permission request: %v (hits=%d)", promptErr, testClient.permissionHits.Load())
		}
		t.Fatalf("expected at least one session/request_permission from zero acp (hits=%d)", testClient.permissionHits.Load())
	}
}

// zeroACPLocalModelUnreachable reports the expected lab case where zero's ACP
// session is up but the selected model server is not listening (#217). Other
// JSON-RPC failures stay fatal so a real ACP protocol break is not skipped.
func zeroACPLocalModelUnreachable(err error) bool {
	if err == nil {
		return false
	}
	msg := err.Error()
	lower := strings.ToLower(msg)
	if !strings.Contains(msg, "-32603") {
		return false
	}
	return strings.Contains(lower, "upstream unreachable") || strings.Contains(lower, "connection refused")
}

func TestZeroACPLocalModelUnreachable(t *testing.T) {
	t.Parallel()
	cases := []struct {
		msg  string
		want bool
	}{
		{msg: "", want: false},
		{
			msg:  `{"code":-32603,"message":"upstream unreachable: the model server could not connect to 127.0.0.1:8091 (connection refused)"}`,
			want: true,
		},
		{msg: "session/prompt protocol mismatch", want: false},
		{msg: `{"code":-32603,"message":"internal error"}`, want: false},
		{msg: "connection refused without json-rpc code", want: false},
	}
	for _, tc := range cases {
		var err error
		if tc.msg != "" {
			err = errors.New(tc.msg)
		}
		if got := zeroACPLocalModelUnreachable(err); got != tc.want {
			t.Fatalf("zeroACPLocalModelUnreachable(%q) = %v, want %v", tc.msg, got, tc.want)
		}
	}
}

func mustTestCwd(t *testing.T) string {
	t.Helper()
	wd, err := os.Getwd()
	if err != nil {
		t.Fatal(err)
	}
	return wd
}

func strPtr(s string) *string { return &s }
