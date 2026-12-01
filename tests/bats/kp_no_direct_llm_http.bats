#!/usr/bin/env bats
# KP goes through the harness (operator rule, KP #247): no component may talk to a model
# endpoint (Ollama, OpenAI-compatible, OpenRouter) on its own. Every model call is a harness
# call: kp-review-phased / kp-validate-phased / kp-issue-triage / kp-review over ACP (or exec),
# and the TUI judges call those CLIs. The old HTTP ladder (go/kpreview) is gone.
#
# The single exception below is not a judgment call: it is the substrate health probe.

load test_helper

# file: reason it is allowed
ALLOWED_LLM_HTTP=(
  "fpc/common/kpinference.pas"       # substrate health probe (/api/ps, /v1/models) of kp-health; no prompt is sent
  "scripts/render-kp-man.py"         # man-page prose about kp-health's environment variables; generates docs, sends no request
)

LLM_ENDPOINT_RE='/v1/chat/completions|/api/chat|/api/generate|chat/completions|api\.openai\.com|openrouter\.ai/api|OLLAMA_URL|OPENROUTER_API_KEY|OPENAI_API_KEY'

@test "no KP source talks to an LLM endpoint outside the allow-list" {
  cd "$KP_ROOT"
  local found unexpected="" f ok a
  found="$(grep -rIl -E "$LLM_ENDPOINT_RE" \
    go fpc rust bin pywrap/src tui scripts contrib skills templates 2>/dev/null \
    | grep -v -E '_test\.go$|^fpc/tests/|/testdata/|\.md$|/go\.sum$' | sort)"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    ok=0
    for a in "${ALLOWED_LLM_HTTP[@]}"; do
      [ "$f" = "$a" ] && ok=1
    done
    [ "$ok" -eq 1 ] || unexpected="${unexpected}${f}"$'\n'
  done <<<"$found"
  if [ -n "$unexpected" ]; then
    echo "these files talk to an LLM endpoint outside the harness (KP #247):" >&2
    printf '%s' "$unexpected" >&2
    echo "send the call through the harness (kp-review-phased / go/kpacp), do not add it to the list." >&2
    return 1
  fi
}

@test "the allow-list has no stale entry" {
  cd "$KP_ROOT"
  local a
  for a in "${ALLOWED_LLM_HTTP[@]}"; do
    [ -f "$a" ] || { echo "listed file no longer exists, remove it from the list: $a" >&2; return 1; }
    grep -q -E "$LLM_ENDPOINT_RE|/api/ps|/v1/models" "$a" \
      || { echo "listed file no longer talks to an LLM endpoint, remove it from the list: $a" >&2; return 1; }
  done
}

@test "the old HTTP ladder is gone and nothing imports net/http in the review, ACP or TUI code" {
  cd "$KP_ROOT"
  local f
  for f in go/kpreview/httpchat.go go/kpreview/ladder.go go/kpreview/ladder_policy.go go/kpreview/prompt.go go/kpreview/hardrules.go; do
    [ ! -e "$f" ] || { echo "the HTTP ladder came back: $f (KP #247)" >&2; return 1; }
  done
  run grep -R -n --include=*.go --exclude=*_test.go -E '"net/http"' go/kpreview go/kpscan go/kp-issue-prep go/kpacp go/kp-acp tui
  [ "$status" -eq 1 ]
}

@test "the TUI has no model client of its own: its judges call the KP CLI" {
  cd "$KP_ROOT"
  grep -q '"kp-validate-phased"' tui/kp_tool.go
  ! grep -q '"kp-review"' tui/kp_tool.go  # kp-review removed from the TUI on purpose (#288); judges call kp-validate-phased
  run grep -n -E 'net/http|chat/completions|OLLAMA_URL' tui/main.go
  [ "$status" -eq 1 ]
}

@test "the phased review and the ACP helper never open an HTTP connection to a model" {
  cd "$KP_ROOT"
  run grep -R -n -E 'net/http|fphttpclient|httpsend|ssockets' \
    fpc/common/kpreviewphased.pas fpc/common/kpphased*.pas fpc/common/kpharnessacp.pas fpc/kp-review-phased/kp_review_phased.pas \
    go/kpacp/conn.go go/kpacp/collector.go go/kp-acp/main.go go/kp-acp/server.go
  [ "$status" -eq 1 ]
}

# The HTTP ladder is gone; a doc that still documents one of its knobs sends the operator to a setting that
# does nothing (it drifted once: USAGE, TROUBLESHOOTING, plan banner). docs/plans keeps its history on purpose.
@test "user-facing docs do not document a removed HTTP-ladder knob" {
  cd "$KP_ROOT"
  run grep -R -n -E 'KP_OLLAMA_REASONING_EFFORT|KP_OLLAMA_MAX_TOKENS|KP_REVIEW_LADDER_OLLAMA_MODEL|RunAdversarialLLMLadder|BuildAdversarialPRPrompt|BuildAdversarialIssuePrompt|go/kpreview/(ladder|httpchat|prompt|roundtrip|hardrules)' \
    README.md AGENTS.md docs/USAGE.md docs/TROUBLESHOOTING.md docs/TECH_GUIDE.md docs/OPERATOR_PLAYBOOK.md docs/man docs/deploy contrib skills templates
  if [ "$status" -ne 1 ]; then
    echo "stale mention of a removed knob (KP #212, #247):" >&2
    printf '%s\n' "$output" >&2
    return 1
  fi
}
