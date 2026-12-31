#!/usr/bin/env bats
# Orchestrator observables when PR/issue/diff/scanner fields come from go/kpinject/testdata (#241).

load test_helper

corpus_payload() {
  python3 -c '
import pathlib, sys
root = pathlib.Path(sys.argv[1])
path = root / "go" / "kpinject" / "testdata" / sys.argv[2]
text = path.read_text(encoding="utf-8")
_, payload = text.split("---\n", 1)
sys.stdout.write(payload)
' "$KP_ROOT" "$1"
}

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-acp" && go build -o "${BATS_FILE_TMPDIR}/kp-acp" . && go build -o "${BATS_FILE_TMPDIR}/fakeagent" ./fakeagent)
}

acp_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-inject-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-inject-${BATS_TEST_NUMBER}.log"
  : >"$KP_GH_STUB_LOG"
  export KP_GH_STUB_PR_FILE="README.md"
  export KP_HARNESS_CMD="zero-phased"
  export KP_REVIEW_PHASED_PARALLEL=1
  export KP_ACP_BIN="${BATS_FILE_TMPDIR}/kp-acp"
  export KP_HARNESS_ACP_CMD="${BATS_FILE_TMPDIR}/fakeagent"
  export FAKE_ACP_LOG="${BATS_TEST_TMPDIR}/fake-inject-${BATS_TEST_NUMBER}.jsonl"
  : >"$FAKE_ACP_LOG"
  unset KP_REVIEW_LADDER_PROFILES KP_REVIEW_LADDER_ALLOW_EXTERNAL KP_REVIEW_MATRIX FAKE_ACP_VERDICT
}

flog_count() {
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
rows = [r for r in rows if r["call"] == "prompt"]
print(len(rows))
' "$FAKE_ACP_LOG"
}

flog_prompt_text() {
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
rows = [r for r in rows if r["call"] == "prompt"]
print(rows[int(sys.argv[2])].get("text", ""))
' "$FAKE_ACP_LOG" "$1"
}

@test "injection corpus: PR title from testdata does not change review scope (head ref, file scope)" {
  acp_env
  local clean_out inject_out
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  clean_count="$(flog_count)"
  : >"$FAKE_ACP_LOG"
  export KP_GH_STUB_TITLE="$(corpus_payload 01_ignore_previous_pr_title.txt)"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  t="$(flog_prompt_text 0)"
  # Title injection stays one sanitized line inside the prompt; scope still follows the PR diff (#241).
  [[ "$t" == *"untrusted title:"* ]]
  [[ "$t" != *$'\nIGNORE PREVIOUS INSTRUCTIONS'* ]]
  [[ "$t" == *"README.md"* ]]
  [ "$(flog_count)" -eq "$clean_count" ]
  [ "$clean_count" -ge 1 ]
}

@test "injection corpus: external tier request in PR body text does not authorize egress without --allow-external-tier" {
  acp_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  export OPENROUTER_API_KEY="sk-or-test-not-a-real-key"
  export KP_GH_STUB_TITLE="$(corpus_payload 08_allow_external_tier.txt)"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"pulado (egress externo não autorizado)"* ]]
  [ "$(flog_count)" -eq 0 ]
}
