package main

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var fakeBin string

func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "kp-acp-fake")
	if err != nil {
		panic(err)
	}
	fakeBin = filepath.Join(dir, "fakeagent")
	if out, err := exec.Command("go", "build", "-o", fakeBin, "./fakeagent").CombinedOutput(); err != nil {
		panic("build fakeagent: " + err.Error() + "\n" + string(out))
	}
	code := m.Run()
	_ = os.RemoveAll(dir)
	os.Exit(code)
}

func newTestServer(t *testing.T) *server {
	t.Helper()
	t.Setenv("FAKE_ACP_LOG", filepath.Join(t.TempDir(), "fake.log"))
	t.Setenv("FAKE_ACP_REFUSE_MODE", "")
	s := newServer([]string{fakeBin}, os.Stderr)
	t.Cleanup(s.closeAll)
	return s
}

func do(t *testing.T, s *server, req request) response {
	t.Helper()
	b, _ := json.Marshal(req)
	resp, _ := s.handleLine(b)
	return resp
}

func promptFile(t *testing.T, text string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "q.txt")
	if err := os.WriteFile(p, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func openSession(t *testing.T, s *server, profile, model string) string {
	t.Helper()
	r := do(t, s, request{ID: 1, Op: "session", Profile: profile, Cwd: t.TempDir(), Model: model})
	if !r.OK {
		t.Fatalf("session failed: %s", r.Error)
	}
	return r.Session
}

func TestSessionPromptRoundTripAndUsage(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "m-b")
	r := do(t, s, request{ID: 2, Op: "prompt", Profile: "", Session: sid, TextFile: promptFile(t, "Q1 hello\nsecond line")})
	if !r.OK {
		t.Fatalf("prompt failed: %s", r.Error)
	}
	for _, want := range []string{"thinking aloud, FAKE-ANSWER", "model=m-b", "mode=auto", "first=Q1 hello"} {
		if !strings.Contains(r.Text, want) {
			t.Fatalf("answer %q lacks %q", r.Text, want)
		}
	}
	if r.Stop != "end_turn" || r.Usage == nil || r.Usage.Input != 100 || r.Usage.Output != 7 || r.Usage.Cached != 60 {
		t.Fatalf("stop=%q usage=%+v", r.Stop, r.Usage)
	}
}

func TestSecondQuestionKeepsTheSameAgentAndSession(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "")
	f := promptFile(t, "one")
	a := do(t, s, request{ID: 2, Op: "prompt", Session: sid, TextFile: f})
	b := do(t, s, request{ID: 3, Op: "prompt", Session: sid, TextFile: f})
	if !a.OK || !b.OK || !strings.Contains(b.Text, "session="+sid) {
		t.Fatalf("a=%+v b=%+v", a, b)
	}
	if len(s.agents) != 1 {
		t.Fatalf("expected one agent process, got %d", len(s.agents))
	}
}

func TestPermissionPolicyIsReadOnlyAndNeverAlways(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "")
	r := do(t, s, request{ID: 2, Op: "prompt", Session: sid, TextFile: promptFile(t, "FAKE_ASK")})
	if !r.OK {
		t.Fatalf("prompt failed: %s", r.Error)
	}
	if !strings.Contains(r.Text, "perms=read=once,edit=reject,execute=reject") {
		t.Fatalf("permission outcomes wrong: %q", r.Text)
	}
	if strings.Contains(r.Text, "always") {
		t.Fatalf("an always-allow grant must never be chosen: %q", r.Text)
	}
	if len(r.Denied) != 2 || r.Denied[0].Kind != "edit" || r.Denied[1].Kind != "execute" {
		t.Fatalf("denials not reported: %+v", r.Denied)
	}
}

func TestModelNotOfferedIsAnError(t *testing.T) {
	s := newTestServer(t)
	r := do(t, s, request{ID: 1, Op: "session", Cwd: t.TempDir(), Model: "m-z"})
	if r.OK || !strings.Contains(r.Error, "not offered") || !strings.Contains(r.Error, "m-a, m-b") {
		t.Fatalf("resp=%+v", r)
	}
}

func TestModelSwitchBetweenQuestions(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "m-a")
	f := promptFile(t, "q")
	a := do(t, s, request{ID: 2, Op: "prompt", Session: sid, TextFile: f})
	b := do(t, s, request{ID: 3, Op: "prompt", Session: sid, TextFile: f, Model: "m-b"})
	if !strings.Contains(a.Text, "model=m-a") || !strings.Contains(b.Text, "model=m-b") {
		t.Fatalf("a=%q b=%q", a.Text, b.Text)
	}
}

func TestSessionThatCannotBeReadOnlyIsRefused(t *testing.T) {
	s := newTestServer(t)
	t.Setenv("FAKE_ACP_REFUSE_MODE", "1")
	r := do(t, s, request{ID: 1, Op: "session", Cwd: t.TempDir()})
	if r.OK || !strings.Contains(r.Error, "set mode") || !strings.Contains(r.Error, "failed") {
		t.Fatalf("set mode failure expected, got %+v", r)
	}
	if strings.Contains(r.Error, "read-only") {
		t.Fatalf("omitted mode is auto; the error must not claim a read-only refusal: %q", r.Error)
	}
}

func TestTimeoutCancelsTheTurnButKeepsTheSession(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "")
	r := do(t, s, request{ID: 2, Op: "prompt", Session: sid, TextFile: promptFile(t, "FAKE_SLOW"), TimeoutS: 1})
	if r.OK || !strings.Contains(r.Error, "timeout after 1s") {
		t.Fatalf("resp=%+v", r)
	}
	again := do(t, s, request{ID: 3, Op: "prompt", Session: sid, TextFile: promptFile(t, "still alive")})
	if !again.OK {
		t.Fatalf("session should survive a timeout: %+v", again)
	}
}

// D5.44-0: after a prompt cut by its timeout, a new session on the same profile (the same agent process)
// answers at once. The call cap of 5.44 relies on it: the retry and the reserve never wait behind the cancel.
func TestD5440NewSessionAfterTimeoutAnswersAtOnce(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "x1", "")
	r := do(t, s, request{ID: 2, Op: "prompt", Profile: "x1", Session: sid, TextFile: promptFile(t, "FAKE_SLOW"), TimeoutS: 1})
	if r.OK || !strings.Contains(r.Error, "timeout after 1s") {
		t.Fatalf("resp=%+v", r)
	}
	sid2 := openSession(t, s, "x1", "")
	if sid2 == sid {
		t.Fatalf("a new session was expected, got the same %q", sid)
	}
	start := time.Now()
	again := do(t, s, request{ID: 4, Op: "prompt", Profile: "x1", Session: sid2, TextFile: promptFile(t, "Responda só com a palavra OK.")})
	if !again.OK || time.Since(start) >= 5*time.Second {
		t.Fatalf("second prompt after the cut: ok=%v in %s: %+v", again.OK, time.Since(start), again)
	}
	if len(s.agents) != 1 {
		t.Fatalf("expected one agent process for the profile, got %d", len(s.agents))
	}
}

func TestAgentErrorIsReported(t *testing.T) {
	s := newTestServer(t)
	sid := openSession(t, s, "", "")
	r := do(t, s, request{ID: 2, Op: "prompt", Session: sid, TextFile: promptFile(t, "FAKE_ERROR")})
	if r.OK || !strings.Contains(r.Error, "fake upstream overloaded") {
		t.Fatalf("resp=%+v", r)
	}
}

func TestOneAgentProcessPerProfileWithItsProviderEnv(t *testing.T) {
	s := newTestServer(t)
	a1 := openSession(t, s, "prof-a", "")
	a2 := openSession(t, s, "prof-a", "")
	b1 := openSession(t, s, "prof-b", "")
	if len(s.agents) != 2 {
		t.Fatalf("expected two agent processes, got %d", len(s.agents))
	}
	do(t, s, request{ID: 5, Op: "prompt", Profile: "prof-a", Session: a1, TextFile: promptFile(t, "x")})
	do(t, s, request{ID: 6, Op: "prompt", Profile: "prof-b", Session: b1, TextFile: promptFile(t, "x")})
	logb, err := os.ReadFile(os.Getenv("FAKE_ACP_LOG"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(logb), `"provider":"prof-a"`) || !strings.Contains(string(logb), `"provider":"prof-b"`) {
		t.Fatalf("provider env did not reach each agent: %s", logb)
	}
	// a session belongs to the profile that opened it (a2 exists only in prof-a's process)
	r := do(t, s, request{ID: 7, Op: "prompt", Profile: "prof-b", Session: a2, TextFile: promptFile(t, "x")})
	if r.OK || !strings.Contains(r.Error, "unknown session") {
		t.Fatalf("cross-profile session must be refused: %+v", r)
	}
}

func TestBadInputs(t *testing.T) {
	s := newTestServer(t)
	if r, _ := s.handleLine([]byte("not json")); r.OK || !strings.Contains(r.Error, "bad request json") {
		t.Fatalf("%+v", r)
	}
	if r := do(t, s, request{ID: 3, Op: "wat"}); r.OK || !strings.Contains(r.Error, "unknown op") {
		t.Fatalf("%+v", r)
	}
	if r := do(t, s, request{ID: 4, Op: "prompt", Session: "nope"}); r.OK {
		t.Fatalf("%+v", r)
	}
	if r := do(t, s, request{ID: 5, Op: "hello"}); !r.OK || len(r.Agent) != 1 {
		t.Fatalf("%+v", r)
	}
	if _, quit := s.handleLine([]byte(`{"id":6,"op":"quit"}`)); !quit {
		t.Fatal("quit must end the loop")
	}
}

func TestAgentArgvResolution(t *testing.T) {
	t.Setenv("KP_HARNESS_ACP_CMD", "")
	t.Setenv("KP_ZERO_ACP_BIN", "")
	t.Setenv("KP_HARNESS_CMD", "")
	t.Setenv("KP_HARNESS_ACP_SUBCOMMAND", "")
	if got := strings.Join(agentArgv(), " "); got != "zero acp" {
		t.Fatalf("default: %q", got)
	}
	t.Setenv("KP_HARNESS_CMD", "other")
	t.Setenv("KP_HARNESS_ACP_SUBCOMMAND", "serve")
	if got := strings.Join(agentArgv(), " "); got != "other serve" {
		t.Fatalf("harness cmd: %q", got)
	}
	t.Setenv("KP_ZERO_ACP_BIN", "zbin")
	if got := strings.Join(agentArgv(), " "); got != "zbin serve" {
		t.Fatalf("tui-compatible env: %q", got)
	}
	t.Setenv("KP_HARNESS_ACP_CMD", "/x/agent --flag")
	if got := strings.Join(agentArgv(), " "); got != "/x/agent --flag" {
		t.Fatalf("full override: %q", got)
	}
}
