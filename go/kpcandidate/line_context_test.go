package kpcandidate

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/DataBoar/keen-platypus/go/kpreceipt"
)

func TestLineContextDismiss_rules(t *testing.T) {
	root := t.TempDir()
	write := func(rel, body string) {
		t.Helper()
		path := filepath.Join(root, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	planted := "aws_key = \"AKIA" + strings.Repeat("A", 16) + "\"\n"
	write("docs/ops.md", "curl http://127.0.0.1:8088/status\ncurl -H \"Authorization: Bearer demo\" http://127.0.0.1/\n")
	write("docs/prose.md", "**Purpose:** When **CI fails** to publish\n")
	write("tests/planted.py", planted)
	write("tests/test_app.py", "def test_bind():\n    assert True\n    s.bind(('0.0.0.0', 1))\n    open('/tmp/x')\n    Environment(autoescape=False)\n")
	write("api/handler.py", "def handle():\n    assert ready\n")
	write("tests/not_test.py", "def helper():\n    assert ready\n")
	write("tests/sibling.py", "def test_foo():\n    assert True\n\ndef real_helper():\n    assert ready\n")
	write("tests/data/hybrid_hostile_token.jwt", "not-a-secret\n")
	write("tests/data/customer.jwt", planted)

	v := &LineContextDismiss{Root: root}
	cases := []struct {
		name   string
		f      kpreceipt.Finding
		want   Decision
		reason string
	}{
		{"curl without header", findingAt("gitleaks", "curl-auth-header@abc", "docs/ops.md", 1), DecisionDismissed, reasonCurlNoHeader},
		{"curl with header in docs", findingAt("gitleaks", "curl-auth-header@abc", "docs/ops.md", 2), DecisionUndecided, ""},
		{"prose api key", findingAt("gitleaks", "generic-api-key@abc", "docs/prose.md", 1), DecisionDismissed, reasonProseKey},
		{"planted key under tests", findingAt("gitleaks", "generic-api-key@abc", "tests/planted.py", 1), DecisionUndecided, ""},
		{"bandit assert in test function", findingAt("bandit", "B101", "tests/test_app.py", 2), DecisionDismissed, "bandit B101: trigger inside a test function"},
		{"bandit bind in test function", findingAt("bandit", "B104", "tests/test_app.py", 3), DecisionDismissed, "bandit B104: trigger inside a test function"},
		{"bandit tmp in test function", findingAt("bandit", "B108", "tests/test_app.py", 4), DecisionDismissed, "bandit B108: trigger inside a test function"},
		{"bandit autoescape in test function", findingAt("bandit", "B701", "tests/test_app.py", 5), DecisionDismissed, "bandit B701: trigger inside a test function"},
		{"bandit assert in api", findingAt("bandit", "B101", "api/handler.py", 2), DecisionUndecided, ""},
		{"bandit assert in tests without test function", findingAt("bandit", "B101", "tests/not_test.py", 2), DecisionUndecided, ""},
		{"bandit assert in sibling after a test", findingAt("bandit", "B101", "tests/sibling.py", 5), DecisionUndecided, ""},
		{"hybrid hostile jwt", findingAt("gitleaks", "jwt", "tests/data/hybrid_hostile_token.jwt", 1), DecisionDismissed, reasonJWTFixture},
		{"other jwt under tests/data", findingAt("gitleaks", "generic-api-key@abc", "tests/data/customer.jwt", 1), DecisionUndecided, ""},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			res, err := v.Validate(context.Background(), tc.f)
			if err != nil {
				t.Fatal(err)
			}
			if res.Decision == DecisionConfirmed {
				t.Fatal("line context must not confirm")
			}
			if res.Decision != tc.want {
				t.Fatalf("decision %v want %v (%s)", res.Decision, tc.want, res.Reason)
			}
			if res.Reason != tc.reason {
				t.Fatalf("reason %q want %q", res.Reason, tc.reason)
			}
		})
	}
}

func TestLineContextDismiss_missingFileStaysUndecided(t *testing.T) {
	v := &LineContextDismiss{Root: t.TempDir()}
	res, err := v.Validate(context.Background(), findingAt("gitleaks", "generic-api-key@abc", "tests/planted.py", 1))
	if err != nil {
		t.Fatal(err)
	}
	if res.Decision != DecisionUndecided {
		t.Fatalf("decision %v", res.Decision)
	}
}

func TestLineContextDismiss_historicalBlob(t *testing.T) {
	root := initGitRepo(t)
	body := "curl http://127.0.0.1:8088/status\n"
	if err := os.WriteFile(filepath.Join(root, "docs.md"), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	git(t, root, "add", "docs.md")
	git(t, root, "commit", "-m", "add")
	sha := strings.TrimSpace(git(t, root, "rev-parse", "HEAD"))
	os.WriteFile(filepath.Join(root, "docs.md"), []byte("curl -H \"Authorization: Bearer now\" http://127.0.0.1/\n"), 0o644)
	v := &LineContextDismiss{Root: root}
	f := findingAt("gitleaks", "curl-auth-header@abc", "docs.md", 1)
	f.Commit = sha
	res, err := v.Validate(context.Background(), f)
	if err != nil {
		t.Fatal(err)
	}
	if res.Decision != DecisionDismissed {
		t.Fatalf("historical line must dismiss, got %v %s", res.Decision, res.Reason)
	}
	f.Commit = strings.Repeat("b", 40)
	res, err = v.Validate(context.Background(), f)
	if err != nil {
		t.Fatal(err)
	}
	if res.Decision != DecisionUndecided {
		t.Fatalf("unreadable blob must stay undecided, got %v", res.Decision)
	}
}

func TestRunner_llmConfirmationDoesNotConfirm(t *testing.T) {
	r := &Runner{Validators: []CandidateValidator{llmConfirm{}}}
	_, err := r.ProcessFinding(context.Background(), suspectedFinding("R-llm"))
	if err == nil || !strings.Contains(err.Error(), "deterministic") {
		t.Fatalf("err %v", err)
	}
}

type llmConfirm struct{}

func (llmConfirm) Kind() ValidatorKind { return ValidatorCallSiteCheck }
func (llmConfirm) Tool() string        { return "llm-check" }
func (llmConfirm) Validate(context.Context, kpreceipt.Finding) (ValidateResult, error) {
	return ValidateResult{
		Decision: DecisionConfirmed,
		Reason:   "model said yes",
		Confirmation: kpreceipt.Confirmation{
			Source:   kpreceipt.ConfirmationLLM,
			Tool:     "llm-check",
			Evidence: "model said yes",
		},
	}, nil
}

func findingAt(tool, rule, path string, line int) kpreceipt.Finding {
	return kpreceipt.Finding{
		RuleID:         rule,
		Tool:           tool,
		ToolSeverity:   "high",
		CandidateState: kpreceipt.CandidateSuspected,
		Location: kpreceipt.Location{
			Path:        path,
			StartLine:   line,
			EndLine:     line,
			SnapshotSHA: strings.Repeat("a", 40),
		},
	}
}

func initGitRepo(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	git(t, root, "init")
	git(t, root, "config", "user.email", "kp@example.com")
	git(t, root, "config", "user.name", "kp")
	return root
}

func git(t *testing.T, root string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = root
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
	}
	return string(out)
}
