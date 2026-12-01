// fakeagent is a minimal, hermetic ACP agent for the kp-acp and kp-review-phased tests. It
// answers with canned text that echoes what it was asked (model, mode, permission outcomes)
// so a test can prove what the client did. It contains no model and never touches a network.
//
//	FAKE_ACP_LOG            append one JSON line per received call
//	FAKE_ACP_CLAIMS         answer to a "Stage CANDIDATES" question ("\\n" = newline)
//	FAKE_ACP_VERDICT        answer to a "Stage VALIDATE" / "Stage REFUTE" question
//	FAKE_ACP_ASSESS         answer to a "Stage ASSESS" question (port validation)
//	FAKE_ACP_TRIAGE         answer to a "Stage TRIAGE" question (issue triage)
//	FAKE_ACP_ANSWER         answer to any other question
//	FAKE_ACP_FAIL_PROVIDER  the prompt fails when ZERO_PROVIDER equals this name
//	FAKE_ACP_FAIL_MESSAGE   the error text of that failure (default: "provider error: fake <name> overloaded")
//	FAKE_ACP_NO_USAGE       do not report token usage (like zero acp)
//	FAKE_ACP_SLOW_PROMPTS   comma list of prompt numbers, counted from 1 in this process (one process
//	                        per profile); those prompts wait like FAKE_SLOW: until the ACP cancel, or
//	                        until the end of the wait, when they answer normally (keen-platypus#530)
//	FAKE_ACP_SLOW_PROVIDER  FAKE_ACP_SLOW_PROMPTS only applies when ZERO_PROVIDER equals this name
//	FAKE_ACP_SLOW_S         the wait of FAKE_SLOW and of FAKE_ACP_SLOW_PROMPTS, in seconds (default: 30)
//	FAKE_ACP_VERDICT_REQUIRES  a VALIDATE/REFUTE prompt without this text answers UNVERIFIABLE
//	FAKE_ACP_SESSION_EVENTS_DIR  each prompt appends to <dir>/<session>/events.jsonl a "message" line
//	                        (the prompt) and, unless the call fails, a "provider_usage" line, in the
//	                        envelope of the real zero (keen-platypus#465)
//	FAKE_ACP_RESOLVED_MODELS  comma list; the resolvedModel of each provider_usage, in turn
//	FAKE_ACP_ON_PROMPT_CMD  executable run (no shell) at each prompt before answering, with
//	                        FAKE_ACP_SESSION and FAKE_ACP_SEQ set; a non-zero exit fails the prompt
package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/coder/acp-go-sdk"
)

type fake struct {
	conn    *acp.AgentSideConnection
	mu      sync.Mutex
	n       int
	model   map[string]string
	mode    map[string]string
	cancels map[string]context.CancelFunc
	prompts int // prompts received by this process, for the resolvedModel rotation and FAKE_ACP_SEQ
	events  int // event ids of the session files
}

var _ acp.Agent = (*fake)(nil)

func logf(kind string, kv map[string]any) {
	p := os.Getenv("FAKE_ACP_LOG")
	if p == "" {
		return
	}
	kv["call"] = kind
	b, _ := json.Marshal(kv)
	f, err := os.OpenFile(p, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600) //#nosec G703,G304 -- test/fake ACP agent helper; KP-controlled path
	if err != nil {
		return
	}
	defer f.Close()
	_, _ = f.Write(append(b, '\n'))
}

func (f *fake) Initialize(context.Context, acp.InitializeRequest) (acp.InitializeResponse, error) {
	return acp.InitializeResponse{ProtocolVersion: acp.ProtocolVersionNumber, AuthMethods: []acp.AuthMethod{}}, nil
}

func (f *fake) options(sid string) []acp.SessionConfigOption {
	vals := modelOptions()
	return []acp.SessionConfigOption{{Select: &acp.SessionConfigOptionSelect{
		Id: "model", Name: "Model", Type: "select",
		CurrentValue: acp.SessionConfigValueId(f.model[sid]),
		Options:      acp.SessionConfigSelectOptions{Ungrouped: &vals},
	}}}
}

// modelOptions is the model list of every fake session; "auto" is the router alias (keen-platypus#465).
func modelOptions() acp.SessionConfigSelectOptionsUngrouped {
	return acp.SessionConfigSelectOptionsUngrouped{
		{Name: "A", Value: "m-a"}, {Name: "B", Value: "m-b"}, {Name: "Auto", Value: "auto"},
	}
}

// resolvedModelAt is the n-th (1-based) model of FAKE_ACP_RESOLVED_MODELS, in turn; "" when unset.
func resolvedModelAt(list string, n int) string {
	var models []string
	for _, m := range strings.Split(list, ",") {
		if m = strings.TrimSpace(m); m != "" {
			models = append(models, m)
		}
	}
	if len(models) == 0 || n < 1 {
		return ""
	}
	return models[(n-1)%len(models)]
}

// appendSessionEvents writes what the real zero writes to its session store for one prompt:
// a "message" line with the prompt and, when the provider answered, a "provider_usage" line.
func appendSessionEvents(dir, sid string, firstID int, prompt, resolved string, in, out int, failed bool) error {
	sd := filepath.Join(dir, sid)
	if err := os.MkdirAll(sd, 0o700); err != nil {
		return err
	}
	f, err := os.OpenFile(filepath.Join(sd, "events.jsonl"), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600) //#nosec G304 -- test fake; directory set by the test
	if err != nil {
		return err
	}
	defer f.Close()
	now := time.Now().UTC().Format(time.RFC3339Nano)
	lines := []map[string]any{{
		"id": fmt.Sprintf("ev-%d", firstID), "sessionId": sid, "sequence": firstID, "type": "message",
		"createdAt": now, "payload": map[string]any{"role": "user", "content": prompt},
	}}
	if !failed {
		payload := map[string]any{"promptTokens": in, "completionTokens": out, "reasoningTokens": 0, "totalTokens": in + out}
		if resolved != "" {
			payload["resolvedModel"] = resolved
		}
		lines = append(lines, map[string]any{
			"id": fmt.Sprintf("ev-%d", firstID+1), "sessionId": sid, "sequence": firstID + 1, "type": "provider_usage",
			"createdAt": now, "payload": payload,
		})
	}
	for _, l := range lines {
		b, err := json.Marshal(l)
		if err != nil {
			return err
		}
		if _, err := f.Write(append(b, '\n')); err != nil {
			return err
		}
	}
	return nil
}

// slowListed says whether the n-th (1-based) prompt of this process is in FAKE_ACP_SLOW_PROMPTS, for
// the profile FAKE_ACP_SLOW_PROVIDER names (empty: every profile).
func slowListed(list, only, provider string, n int) bool {
	if only != "" && only != provider {
		return false
	}
	for _, s := range strings.Split(list, ",") {
		if v, err := strconv.Atoi(strings.TrimSpace(s)); err == nil && v == n {
			return true
		}
	}
	return false
}

// slowWait is how long a slow prompt waits for the cancel before answering: FAKE_ACP_SLOW_S seconds,
// or 30 when unset or not a positive integer.
func slowWait(s string) time.Duration {
	if v, err := strconv.Atoi(s); err == nil && v > 0 {
		return time.Duration(v) * time.Second
	}
	return 30 * time.Second
}

// runOnPromptCmd runs FAKE_ACP_ON_PROMPT_CMD, without a shell, as the test's stand-in for the proxy.
func runOnPromptCmd(cmd, sid string, seq int) error {
	if cmd == "" {
		return nil
	}
	c := exec.Command(cmd) //#nosec G204 -- test fake; executable chosen by the test
	c.Env = append(os.Environ(), "FAKE_ACP_SESSION="+sid, "FAKE_ACP_SEQ="+strconv.Itoa(seq))
	if out, err := c.CombinedOutput(); err != nil {
		return fmt.Errorf("on-prompt command failed: %v: %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}

func (f *fake) NewSession(_ context.Context, p acp.NewSessionRequest) (acp.NewSessionResponse, error) {
	f.mu.Lock()
	f.n++
	sid := fmt.Sprintf("fake-%d", f.n)
	f.model[sid] = "m-a"
	f.mu.Unlock()
	logf("new_session", map[string]any{
		"session": sid, "cwd": p.Cwd, "provider": os.Getenv("ZERO_PROVIDER"),
		"header_timeout":      os.Getenv("ZERO_RESPONSE_HEADER_TIMEOUT"),
		"stream_idle_timeout": os.Getenv("ZERO_STREAM_IDLE_TIMEOUT"),
	})
	return acp.NewSessionResponse{SessionId: acp.SessionId(sid), ConfigOptions: f.options(sid)}, nil
}

func (f *fake) SetSessionMode(_ context.Context, p acp.SetSessionModeRequest) (acp.SetSessionModeResponse, error) {
	logf("set_mode", map[string]any{"session": string(p.SessionId), "mode": string(p.ModeId)})
	if os.Getenv("FAKE_ACP_REFUSE_MODE") != "" {
		return acp.SetSessionModeResponse{}, fmt.Errorf("mode refused by fake agent")
	}
	f.mu.Lock()
	f.mode[string(p.SessionId)] = string(p.ModeId)
	f.mu.Unlock()
	return acp.SetSessionModeResponse{}, nil
}

func (f *fake) SetSessionConfigOption(_ context.Context, p acp.SetSessionConfigOptionRequest) (acp.SetSessionConfigOptionResponse, error) {
	if p.ValueId == nil {
		return acp.SetSessionConfigOptionResponse{}, fmt.Errorf("only select options")
	}
	sid := string(p.ValueId.SessionId)
	logf("set_config", map[string]any{"session": sid, "config": string(p.ValueId.ConfigId), "value": string(p.ValueId.Value)})
	f.mu.Lock()
	f.model[sid] = string(p.ValueId.Value)
	f.mu.Unlock()
	return acp.SetSessionConfigOptionResponse{ConfigOptions: f.options(sid)}, nil
}

func (f *fake) permission(ctx context.Context, sid, kind, title string) string {
	k := acp.ToolKind(kind)
	res, err := f.conn.RequestPermission(ctx, acp.RequestPermissionRequest{
		SessionId: acp.SessionId(sid),
		ToolCall:  acp.ToolCallUpdate{ToolCallId: acp.ToolCallId("t-" + kind), Title: &title, Kind: &k},
		Options: []acp.PermissionOption{
			{Kind: acp.PermissionOptionKindAllowAlways, Name: "always", OptionId: "always"},
			{Kind: acp.PermissionOptionKindAllowOnce, Name: "once", OptionId: "once"},
			{Kind: acp.PermissionOptionKindRejectOnce, Name: "reject", OptionId: "reject"},
		},
	})
	if err != nil {
		return kind + "=error"
	}
	if res.Outcome.Selected != nil {
		return kind + "=" + string(res.Outcome.Selected.OptionId)
	}
	return kind + "=cancelled"
}

func (f *fake) Prompt(ctx context.Context, p acp.PromptRequest) (acp.PromptResponse, error) {
	sid := string(p.SessionId)
	text := ""
	for _, b := range p.Prompt {
		if b.Text != nil {
			text += b.Text.Text
		}
	}
	ctx, cancel := context.WithCancel(ctx)
	f.mu.Lock()
	f.cancels[sid] = cancel
	model, mode := f.model[sid], f.mode[sid]
	f.mu.Unlock()
	defer cancel()
	first := strings.SplitN(text, "\n", 2)[0]
	logf("prompt", map[string]any{"session": sid, "first_line": first, "chars": len(text), "text": text, "provider": os.Getenv("ZERO_PROVIDER")})
	f.mu.Lock()
	f.prompts++
	seq := f.prompts
	evID := f.events + 1
	f.events += 2
	f.mu.Unlock()
	failProvider := os.Getenv("FAKE_ACP_FAIL_PROVIDER")
	failed := failProvider != "" && failProvider == os.Getenv("ZERO_PROVIDER")
	if dir := os.Getenv("FAKE_ACP_SESSION_EVENTS_DIR"); dir != "" {
		if err := appendSessionEvents(dir, sid, evID, text, resolvedModelAt(os.Getenv("FAKE_ACP_RESOLVED_MODELS"), seq), 100, 7, failed); err != nil {
			return acp.PromptResponse{}, err
		}
	}
	if err := runOnPromptCmd(os.Getenv("FAKE_ACP_ON_PROMPT_CMD"), sid, seq); err != nil {
		return acp.PromptResponse{}, err
	}
	if failed {
		if msg := os.Getenv("FAKE_ACP_FAIL_MESSAGE"); msg != "" {
			return acp.PromptResponse{}, fmt.Errorf("%s", msg)
		}
		return acp.PromptResponse{}, fmt.Errorf("provider error: fake %s overloaded", failProvider)
	}

	if strings.Contains(text, "FAKE_ERROR") {
		return acp.PromptResponse{}, fmt.Errorf("provider error: fake upstream overloaded")
	}
	if strings.Contains(text, "FAKE_SLOW") ||
		slowListed(os.Getenv("FAKE_ACP_SLOW_PROMPTS"), os.Getenv("FAKE_ACP_SLOW_PROVIDER"), os.Getenv("ZERO_PROVIDER"), seq) {
		select {
		case <-time.After(slowWait(os.Getenv("FAKE_ACP_SLOW_S"))):
		case <-ctx.Done():
			return acp.PromptResponse{StopReason: acp.StopReasonCancelled}, nil
		}
	}
	perms := []string{}
	if strings.Contains(text, "FAKE_ASK") {
		perms = append(perms, f.permission(ctx, sid, "read", "Read file"))
		perms = append(perms, f.permission(ctx, sid, "edit", "Edit file"))
		perms = append(perms, f.permission(ctx, sid, "execute", "Run command"))
	}
	answer := stageAnswer(text)
	out := fmt.Sprintf("%s\nmeta model=%s mode=%s session=%s first=%s perms=%s", answer, model, mode, sid, first, strings.Join(perms, ","))
	_ = f.conn.SessionUpdate(ctx, acp.SessionNotification{SessionId: p.SessionId, Update: acp.UpdateAgentMessageText("thinking aloud, ")})
	_ = f.conn.SessionUpdate(ctx, acp.SessionNotification{SessionId: p.SessionId, Update: acp.UpdateAgentMessageText(out)})
	if os.Getenv("FAKE_ACP_NO_USAGE") != "" {
		return acp.PromptResponse{StopReason: acp.StopReasonEndTurn}, nil
	}
	in, outTok := 100, 7
	cached := 60
	return acp.PromptResponse{StopReason: acp.StopReasonEndTurn, Usage: &acp.Usage{
		InputTokens: in, OutputTokens: outTok, TotalTokens: in + outTok, CachedReadTokens: &cached,
	}}, nil
}

// stageAnswer is the canned answer to one prompt. With FAKE_ACP_VERDICT_REQUIRES set, a VALIDATE or
// REFUTE prompt that lacks that text gets UNVERIFIABLE: the stand-in for a model that needs the code
// of the claimed line in the prompt to confirm (keen-platypus#466).
func stageAnswer(text string) string {
	answer := os.Getenv("FAKE_ACP_ANSWER")
	switch {
	case strings.Contains(text, "Stage CANDIDATES"):
		answer = os.Getenv("FAKE_ACP_CLAIMS")
		if answer == "" {
			answer = "CLAIM|README.md:1|MEDIUM|fake claim"
		}
	case strings.Contains(text, "Stage ASSESS"):
		answer = os.Getenv("FAKE_ACP_ASSESS")
		if answer == "" {
			answer = "Assessment: not enough evidence to name a vulnerability."
		}
	case strings.Contains(text, "Stage TRIAGE"):
		answer = os.Getenv("FAKE_ACP_TRIAGE")
		if answer == "" {
			answer = "Triage: no actionable defect from this text."
		}
	case strings.Contains(text, "Stage VALIDATE") || strings.Contains(text, "Stage REFUTE"):
		answer = os.Getenv("FAKE_ACP_VERDICT")
		if answer == "" {
			answer = "VERDICT|CONFIRMED|README.md:1|fake evidence"
		}
		if req := os.Getenv("FAKE_ACP_VERDICT_REQUIRES"); req != "" && !strings.Contains(text, req) {
			answer = "VERDICT|UNVERIFIABLE||no code in prompt"
		}
	}
	if answer == "" {
		answer = "FAKE-ANSWER"
	}
	return strings.ReplaceAll(answer, "\\n", "\n")
}

func (f *fake) Cancel(_ context.Context, p acp.CancelNotification) error {
	f.mu.Lock()
	c := f.cancels[string(p.SessionId)]
	f.mu.Unlock()
	if c != nil {
		c()
	}
	return nil
}

func (f *fake) Authenticate(context.Context, acp.AuthenticateRequest) (acp.AuthenticateResponse, error) {
	return acp.AuthenticateResponse{}, nil
}
func (f *fake) Logout(context.Context, acp.LogoutRequest) (acp.LogoutResponse, error) {
	return acp.LogoutResponse{}, acp.NewMethodNotFound(acp.AgentMethodLogout)
}
func (f *fake) CloseSession(context.Context, acp.CloseSessionRequest) (acp.CloseSessionResponse, error) {
	return acp.CloseSessionResponse{}, nil
}
func (f *fake) ListSessions(context.Context, acp.ListSessionsRequest) (acp.ListSessionsResponse, error) {
	return acp.ListSessionsResponse{}, acp.NewMethodNotFound(acp.AgentMethodSessionList)
}
func (f *fake) ResumeSession(context.Context, acp.ResumeSessionRequest) (acp.ResumeSessionResponse, error) {
	return acp.ResumeSessionResponse{}, acp.NewMethodNotFound(acp.AgentMethodSessionResume)
}

func main() {
	f := &fake{model: map[string]string{}, mode: map[string]string{}, cancels: map[string]context.CancelFunc{}}
	f.conn = acp.NewAgentSideConnection(f, os.Stdout, os.Stdin)
	<-f.conn.Done()
}
