package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sort"
	"strings"
	"time"

	"github.com/DataBoar/keen-platypus/go/kpacp"
	"github.com/coder/acp-go-sdk"
)

const (
	defaultTimeoutS = 900
	// defaultMode is auto (2026-10-01). This bridge does not force plan.
	// Read-only is the caller: kp-striker and kp-review-phased pass "plan",
	// and Collector(nil) refuses edit/execute. SetMode failure aborts the session.
	defaultMode = "auto"
)

type request struct {
	ID       int    `json:"id"`
	Op       string `json:"op"`
	Profile  string `json:"profile,omitempty"`
	Cwd      string `json:"cwd,omitempty"`
	Model    string `json:"model,omitempty"`
	Mode     string `json:"mode,omitempty"`
	Session  string `json:"session,omitempty"`
	TextFile string `json:"text_file,omitempty"`
	TimeoutS int    `json:"timeout_s,omitempty"`
}

type usage struct {
	Input  int `json:"input"`
	Output int `json:"output"`
	Cached int `json:"cached,omitempty"`
	Total  int `json:"total"`
}

type response struct {
	ID      int              `json:"id"`
	OK      bool             `json:"ok"`
	Error   string           `json:"error,omitempty"`
	Session string           `json:"session,omitempty"`
	Text    string           `json:"text,omitempty"`
	Stop    string           `json:"stop,omitempty"`
	Usage   *usage           `json:"usage,omitempty"`
	Tools   []kpacp.ToolNote `json:"tools,omitempty"`
	Denied  []kpacp.Denial   `json:"denied,omitempty"`
	Notes   []string         `json:"notes,omitempty"`
	Secs    float64          `json:"secs,omitempty"`
	Agent   []string         `json:"agent,omitempty"`
}

type modelState struct {
	current string
	options []string
}

type agent struct {
	conn   *kpacp.Conn
	col    *kpacp.Collector
	models map[acp.SessionId]*modelState
}

type server struct {
	argv   []string
	stderr io.Writer
	agents map[string]*agent
}

func newServer(argv []string, stderr io.Writer) *server {
	return &server{argv: argv, stderr: stderr, agents: map[string]*agent{}}
}

func agentArgv() []string {
	if v := strings.Fields(os.Getenv("KP_HARNESS_ACP_CMD")); len(v) > 0 {
		return v
	}
	bin := os.Getenv("KP_ZERO_ACP_BIN")
	if bin == "" {
		bin = os.Getenv("KP_HARNESS_CMD")
	}
	if bin == "" {
		bin = "zero"
	}
	sub := os.Getenv("KP_HARNESS_ACP_SUBCOMMAND")
	if sub == "" {
		sub = "acp"
	}
	return []string{bin, sub}
}

func providerEnvName() string {
	if v := os.Getenv("KP_HARNESS_PROVIDER_ENV"); v != "" {
		return v
	}
	return "ZERO_PROVIDER"
}

func (s *server) closeAll() {
	for k, a := range s.agents {
		_ = a.conn.Close()
		delete(s.agents, k)
	}
}

func fail(id int, format string, args ...any) response {
	return response{ID: id, Error: fmt.Sprintf(format, args...)}
}

func (s *server) handleLine(line []byte) (response, bool) {
	var req request
	if err := json.Unmarshal(line, &req); err != nil {
		return fail(0, "bad request json: %v", err), false
	}
	switch req.Op {
	case "hello":
		return response{ID: req.ID, OK: true, Agent: s.argv}, false
	case "session":
		return s.opSession(req), false
	case "prompt":
		return s.opPrompt(req), false
	case "quit":
		s.closeAll()
		return response{ID: req.ID, OK: true}, true
	}
	return fail(req.ID, "unknown op %q", req.Op), false
}

// agentFor returns the agent process of a profile, starting it on first use.
func (s *server) agentFor(ctx context.Context, profile string) (*agent, error) {
	if a, ok := s.agents[profile]; ok {
		return a, nil
	}
	var env []string
	if profile != "" {
		env = append(env, providerEnvName()+"="+profile)
	}
	col := kpacp.NewCollector(nil) // read-only policy: no human is present in a batch run
	conn, err := kpacp.Dial(ctx, kpacp.AgentSpec{Argv: s.argv, Env: env, Stderr: s.stderr}, col, acp.ClientCapabilities{})
	if err != nil {
		return nil, err
	}
	a := &agent{conn: conn, col: col, models: map[acp.SessionId]*modelState{}}
	s.agents[profile] = a
	return a, nil
}

func modelOptions(opts []acp.SessionConfigOption) *modelState {
	for _, o := range opts {
		if o.Select == nil || o.Select.Id != "model" {
			continue
		}
		st := &modelState{current: string(o.Select.CurrentValue)}
		if u := o.Select.Options.Ungrouped; u != nil {
			for _, v := range *u {
				st.options = append(st.options, string(v.Value))
			}
		}
		if g := o.Select.Options.Grouped; g != nil {
			for _, grp := range *g {
				for _, v := range grp.Options {
					st.options = append(st.options, string(v.Value))
				}
			}
		}
		return st
	}
	return &modelState{}
}

// setModel switches the session model when it differs; a model the agent does not offer is
// an error, never silently ignored (the caller asked for that model on purpose).
func (a *agent) setModel(ctx context.Context, sid acp.SessionId, want string) error {
	st := a.models[sid]
	if st == nil {
		st = &modelState{}
		a.models[sid] = st
	}
	if want == "" || want == st.current {
		return nil
	}
	if len(st.options) > 0 {
		found := false
		for _, o := range st.options {
			if o == want {
				found = true
				break
			}
		}
		if !found {
			opts := append([]string(nil), st.options...)
			sort.Strings(opts)
			return fmt.Errorf("model %q is not offered by the agent (offered: %s)", want, strings.Join(opts, ", "))
		}
	}
	if err := a.conn.SetConfig(ctx, sid, "model", want); err != nil {
		return fmt.Errorf("set model %q: %w", want, err)
	}
	st.current = want
	return nil
}

func (s *server) opSession(req request) response {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	a, err := s.agentFor(ctx, req.Profile)
	if err != nil {
		return fail(req.ID, "%v", err)
	}
	ns, err := a.conn.NewSession(ctx, req.Cwd)
	if err != nil {
		return fail(req.ID, "new session: %v", err)
	}
	mode := req.Mode
	if mode == "" {
		mode = defaultMode
	}
	// fail closed: never keep working in a session that might be able to write
	if err := a.conn.SetMode(ctx, ns.SessionId, mode); err != nil {
		return fail(req.ID, "set mode %q failed: %v", mode, err)
	}
	a.models[ns.SessionId] = modelOptions(ns.ConfigOptions)
	if err := a.setModel(ctx, ns.SessionId, req.Model); err != nil {
		return fail(req.ID, "%v", err)
	}
	return response{ID: req.ID, OK: true, Session: string(ns.SessionId)}
}

func (s *server) opPrompt(req request) response {
	a, ok := s.agents[req.Profile]
	if !ok {
		return fail(req.ID, "no agent for profile %q (open a session first)", req.Profile)
	}
	sid := acp.SessionId(req.Session)
	if _, known := a.models[sid]; !known {
		return fail(req.ID, "unknown session %q for profile %q", req.Session, req.Profile)
	}
	body, err := os.ReadFile(req.TextFile)
	if err != nil {
		return fail(req.ID, "read text_file: %v", err)
	}
	timeout := req.TimeoutS
	if timeout <= 0 {
		timeout = defaultTimeoutS
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeout)*time.Second)
	defer cancel()
	if err := a.setModel(ctx, sid, req.Model); err != nil {
		return fail(req.ID, "%v", err)
	}
	started := time.Now()
	pr, perr := a.conn.Prompt(ctx, sid, string(body))
	secs := time.Since(started).Seconds()
	if perr != nil && ctx.Err() != nil {
		a.conn.Cancel(context.Background(), sid)
	}
	text, tools, denied := a.col.Take(sid)
	resp := response{ID: req.ID, Session: req.Session, Text: text, Tools: tools, Denied: denied, Secs: secs}
	if perr != nil {
		if ctx.Err() != nil {
			resp.Error = fmt.Sprintf("timeout after %ds", timeout)
		} else {
			resp.Error = perr.Error()
		}
		return resp
	}
	resp.OK = true
	resp.Stop = string(pr.StopReason)
	if u := pr.Usage; u != nil {
		resp.Usage = &usage{Input: u.InputTokens, Output: u.OutputTokens, Total: u.TotalTokens}
		if u.CachedReadTokens != nil {
			resp.Usage.Cached = *u.CachedReadTokens
		}
	}
	if pr.StopReason != acp.StopReasonEndTurn {
		resp.OK = false
		resp.Error = "turn ended with stop reason " + string(pr.StopReason)
	}
	return resp
}
