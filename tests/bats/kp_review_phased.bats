#!/usr/bin/env bats
# kp-review-phased: every LLM call goes through the harness (KP_HARNESS_CMD). The harness is
# the hermetic stub tests/fixtures/bin-stubs/zero-phased, which logs each exec call as JSON.

load test_helper

phased_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-phased-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-phased-${BATS_TEST_NUMBER}.log"
  : >"$KP_GH_STUB_LOG"
  export KP_GH_STUB_PR_FILE="README.md"
  export KP_CODE_REVIEW_GITLEAKS_BIN="${KP_ROOT}/scripts/.cache/gitleaks"
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-phased-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_REVIEW_LADDER_PROFILES KP_REVIEW_LADDER_ALLOW_EXTERNAL KP_REVIEW_MATRIX \
    KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_FAIL_PROVIDER KP_ZERO_STUB_NO_TOOLS_PROVIDER KP_GH_STUB_DIFF_FAIL \
    KP_ZERO_STUB_PROVIDERS KP_ZERO_STUB_SECOND \
    KP_ZERO_STUB_CLAIMS_BY_PROVIDER KP_ZERO_STUB_CLAIMS_EXCEPT \
    KP_REVIEW_CLJ_STUB_VERDICT ZERO_PROVIDER KP_GH_STUB_FILES KP_GH_STUB_FILES_FAIL KP_GH_STUB_GRAPHQL KP_GH_STUB_TITLE_FAIL \
    KP_GH_STUB_DIFF_PAYLOAD_FILE \
    ZERO_RESPONSE_HEADER_TIMEOUT ZERO_STREAM_IDLE_TIMEOUT
}

# python3 prints one field of the n-th (0-based) logged exec call; "-" when absent
zlog() {
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
n, key = int(sys.argv[2]), sys.argv[3]
if n >= len(rows):
    print("-"); sys.exit(0)
row = rows[n]
val = row.get(key, row["opts"].get(key, "-")) if key != "count" else len(rows)
print(val)
' "$KP_ZERO_STUB_LOG" "$1" "$2"
}

zcount() {
  python3 -c 'import sys; print(sum(1 for l in open(sys.argv[1]) if l.strip()))' "$KP_ZERO_STUB_LOG"
}

@test "kp-review-phased --pr missing is usage exit 2" {
  phased_env
  kp_run "$KP_BIN/kp-review-phased" --repo DataBoar/keen-platypus
  [ "$status" -eq 2 ]
  [[ "$output" == *"--pr obrigatório"* ]]
}

@test "kp-review-phased unknown provider is usage exit 2 (checked against the harness profiles)" {
  phased_env
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --provider nope
  [ "$status" -eq 2 ]
  [[ "$output" == *"provider desconhecido"* ]]
}

@test "kp-review-phased: candidates then validate, both through the harness, validate forks the file session" {
  phased_env
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 0 ]
  [[ "$output" == *"strong PR review ladder"* ]]
  [[ "$output" == *"grounding:** full"* ]]
  [[ "$output" == *"### Confirmed"* ]]
  [[ "$output" == *"README.md:1"* ]]
  [[ "$output" == *"stub evidence"* ]]
  [ "$(zcount)" -eq 2 ]
  # question 1: fresh session, stream-json events, read-only, skill loaded by name
  [ "$(zlog 0 stage)" = "candidates" ]
  [ "$(zlog 0 skill_line)" = "/review-candidates README.md" ]
  [ "$(zlog 0 -o)" = "stream-json" ]
  [ "$(zlog 0 --plan)" = "True" ]
  [ "$(zlog 0 --init-session-id)" != "-" ]
  [ "$(zlog 0 --resume)" = "-" ]
  # question 2: a branch of that session (warm prefix), not a copy of the whole diff again
  [ "$(zlog 1 stage)" = "validate" ]
  [ "$(zlog 1 --fork)" = "$(zlog 0 --init-session-id)" ]
  [ "$(zlog 1 --init-session-id)" != "$(zlog 0 --init-session-id)" ]
  # the answer is the final event, never the reasoning stream
  [[ "$output" != *"thinking that must never be the answer"* ]]
  # tokens of the calls are reported (100 prompt / 60 cached / 7 out, twice)
  [[ "$output" == *"prompt=200 cache=120 saída=14"* ]]
}

@test "kp-review-phased --diff-only skips grounding and the checkout scanner" {
  phased_env
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"grounding:** diff_only"* ]]
  [ "$(zcount)" -eq 2 ]
}

@test "kp-review-phased: a refuted claim is reported as refuted, not confirmed" {
  phased_env
  export KP_ZERO_STUB_VERDICT="VERDICT|REFUTED|README.md:1|the guard exists two lines above"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"nenhuma alegação confirmada"* ]]
  [[ "$output" == *"refutada: the guard exists two lines above"* ]]
}

@test "kp-review-phased: NO_CLAIMS means no validation call" {
  phased_env
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zcount)" -eq 1 ]
  [[ "$output" == *"claims:** 0"* ]]
}

@test "kp-review-phased: an unparseable verdict stays unverified" {
  phased_env
  export KP_ZERO_STUB_VERDICT="I think it is fine"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "${output}${stderr}" == *"format_error"* ]]
  [[ "${output}${stderr}" == *"unverified 1"* ]]
}

@test "kp-review-phased: an off-contract candidates answer climbs, and a total miss is not clean (#286)" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="local-a,local-b"
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  export KP_ZERO_STUB_CLAIMS_BY_PROVIDER='{"local-a":"THOUGHT: yes, the answer is correct."}'
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"format_error"* ]]
  [[ "$output" == *"format_errors:** 1"* ]]
  [[ "$output" == *"NO_CLAIMS"* ]] || [[ "$output" == *"claims:** 0"* ]]
  [ "$(zlog 0 provider)" = "local-a" ]
  [ "$(zlog 1 provider)" = "local-b" ]
  [ "$(zcount)" -eq 2 ]
}

@test "kp-review-phased: every candidates answer off-contract exits 1 and does not say nenhuma (#286)" {
  phased_env
  export KP_ZERO_STUB_CLAIMS="THOUGHT: yes, the answer is correct."
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"format_error"* ]]
  [[ "$output" == *"sem resposta válida no contrato"* ]]
  [[ "$output" != *"nenhuma"* ]]
}

@test "kp-review-phased: ladder falls to the next profile when a tier fails" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="local-a,local-b"
  export KP_ZERO_STUB_FAIL_PROVIDER="local-a"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"tier 1 local-a: falhou rc=3"* ]]
  [[ "$output" == *"tier 2 local-b: ok"* ]]
  [ "$(zlog 0 provider)" = "local-a" ]
  [ "$(zlog 1 provider)" = "local-b" ]
}

@test "kp-review-phased: an external profile is refused without explicit consent" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"pulado (egress externo não autorizado)"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: --allow-external-tier lets the external profile answer" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --allow-external-tier
  [ "$status" -eq 0 ]
  [ "$(zlog 0 provider)" = "ext-c" ]
}

@test "kp-review-phased: an API key in the environment alone does not consent to egress" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  export OPENROUTER_API_KEY="sk-or-test-not-a-real-key"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: the question matrix picks skill, model, effort, profile and session per row" {
  phased_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-${BATS_TEST_NUMBER}.json"
  python3 -c '
import json, sys
m = {"stages": [
  {"id": "cand", "scope": "per_file", "skill": "code-review", "answer": "claims", "session": "new",
   "model": "model-x", "effort": "low", "profile": "local-b", "max_turns": 3,
   "prompt": "Stage CANDIDATES for {file} of PR {pr}"},
  {"id": "val", "scope": "per_claim", "skill": "code-review", "answer": "verdict", "session": "new",
   "prompt": "Stage VALIDATE {claim_loc} {claim_text}"}]}
json.dump(m, open(sys.argv[1], "w"))
' "$KP_REVIEW_MATRIX"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zlog 0 skill_line)" = "/code-review README.md" ]
  [ "$(zlog 0 skill_body)" = "True" ]
  [ "$(zlog 0 -m)" = "model-x" ]
  [ "$(zlog 0 -r)" = "low" ]
  [ "$(zlog 0 provider)" = "local-b" ]
  [ "$(zlog 0 --max-turns)" = "3" ]
  [[ "$(zlog 1 skill_line)" == /code-review\ * ]]
  [ "$(zlog 1 skill_body)" = "True" ]
  [ "$(zlog 1 --fork)" = "-" ]
  [ "$(zlog 1 provider)" = "" ]
}

@test "kp-review-phased: a broken question matrix is a usage error before any harness call" {
  phased_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-bad-${BATS_TEST_NUMBER}.json"
  printf '{"stages":[{"id":"x","scope":"weird"}]}' >"$KP_REVIEW_MATRIX"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 2 ]
  [[ "$output" == *"matriz de perguntas"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "phased matrix without a skill is rejected before any harness call (#389)" {
  phased_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-noskillrow-${BATS_TEST_NUMBER}.json"
  printf '%s' '{"stages":[{"id":"cand","scope":"per_file","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}' >"$KP_REVIEW_MATRIX"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 2 ]
  [[ "$output" == *"skill exigida ausente"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: a failing gh pr diff is reported, never handed to the model as the diff" {
  phased_env
  export KP_GH_STUB_DIFF_FAIL=1
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"gh pr diff falhou"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: without a harness the origin is unverifiable and stays closed" {
  phased_env
  export KP_HARNESS_CMD="no-such-harness"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"o harness não listou perfis"* ]]
}

@test "kp-review-phased: the harness binary comes only from KP_HARNESS_CMD" {
  phased_env
  export KP_HARNESS_CMD="no-such-harness"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --allow-external-tier
  [ "$status" -eq 1 ]
  [[ "$output" == *"harness não encontrado no PATH: no-such-harness"* ]]
}

@test "kp-review-phased: tier-0 monitor closes without any harness call" {
  phased_env
  export XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/kp-review-phased-tier0-xdg"
  mkdir -p "${XDG_CONFIG_HOME}/databoar"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid-tier0.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519-tier0.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_REMORA_DIR="${BATS_TEST_TMPDIR}/fake-remora-phased"
  mkdir -p "$KP_SAGE_REMORA_DIR"
  export KP_REVIEW_CLJ_STUB_VERDICT=monitor
  # The bats job does not install gitleaks. A missing binary is
  # "não instalado" and tier-0 refuses a monitor. This stub is only on
  # this test's PATH; the coverage gate itself stays fail-closed.
  local gl_dir
  gl_dir="${BATS_TEST_TMPDIR}/kp-review-phased-gitleaks-${BATS_TEST_NUMBER}"
  mkdir -p "$gl_dir"
  cat >"${gl_dir}/gitleaks" <<'EOF'
#!/bin/sh
report=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "--report-path" ]; then
    report=$arg
  fi
  prev=$arg
done
if [ -n "$report" ]; then
  printf '%s\n' '[]' >"$report"
fi
exit 0
EOF
  chmod +x "${gl_dir}/gitleaks"
  export PATH="${gl_dir}:${PATH}"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nenhuma chamada LLM"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: --repo must be OWNER/REPO, a value that could rewrite the API path is a usage error (#218)" {
  phased_env
  local bad
  for bad in "DataBoar" "a/b/c" "../x/y" "a/.." "a/b?x=1" "-x/y" "a b/c"; do
    kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo "$bad"
    [ "$status" -eq 2 ] || { echo "not refused: $bad (status $status)" >&2; return 1; }
    [[ "$output" == *"--repo deve ser OWNER/REPO"* ]]
  done
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: a failing files query is an error, never parsed as a list of changed files" {
  phased_env
  export KP_GH_STUB_FILES_FAIL=1
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$output" == *"falhou (PR ou repositório inexistente, ou sem acesso)"* ]]
  [[ "$output" == *"HTTP 404"* ]]
  [[ "$output" != *"checkout_missing"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: --pr N of an issue says so, with the title and the PR that closes it (#304)" {
  phased_env
  export KP_GH_STUB_FILES_FAIL=1 KP_GH_STUB_TITLE_FAIL=1
  export KP_GH_STUB_GRAPHQL='{"data":{"repository":{"issueOrPullRequest":{"__typename":"Issue","title":"feat: busca","closedByPullRequestsReferences":{"nodes":[{"number":12,"repository":{"nameWithOwner":"DataBoar/keen-platypus"}}]}}}}}'
  kp_run "$KP_BIN/kp-review-phased" --pr 11 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$output" == *'#11 é uma issue ("feat: busca"), não um PR. PRs que a fecham: #12'* ]]
  [[ "$output" != *"falhou (PR ou repositório inexistente"* ]]
  [[ "$output" == *"refused reason=gh_failed"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: --pr N that does not exist, or without access, keeps the error and says which (#304)" {
  phased_env
  export KP_GH_STUB_FILES_FAIL=1 KP_GH_STUB_TITLE_FAIL=1
  export KP_GH_STUB_GRAPHQL='{"data":{"repository":{"issueOrPullRequest":null}},"errors":[{"type":"NOT_FOUND"}]}'
  kp_run "$KP_BIN/kp-review-phased" --pr 99999 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$output" == *"falhou (PR ou repositório inexistente, ou sem acesso)"* ]]
  [[ "$output" == *"#99999 não existe em DataBoar/keen-platypus, nem como PR nem como issue."* ]]
  export KP_GH_STUB_GRAPHQL='{"data":{"repository":null},"errors":[{"type":"NOT_FOUND"}]}'
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$output" == *"o repositório DataBoar/keen-platypus não existe, ou é privado e a conta do gh não tem acesso a ele."* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased: a PR that removes a file is still grounded, and nothing is asked about the removed file (#221)" {
  phased_env
  export KP_GH_STUB_FILES='modified\tREADME.md\nremoved\tdocs/removed-in-this-pr.txt'
  [ ! -e "$KP_ROOT/docs/removed-in-this-pr.txt" ]
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 0 ]
  [[ "$output" == *"grounding:** full"* ]]
  [[ "$output" != *"checkout_missing"* ]]
  [ "$(zcount)" -ge 1 ]
  [ "$(zlog 0 skill_line)" = "/review-candidates README.md" ]
  local i
  for i in $(seq 0 $(( $(zcount) - 1 ))); do
    [[ "$(zlog "$i" skill_line)" != *"removed-in-this-pr.txt"* ]] || { echo "asked about the removed file (call $i)" >&2; return 1; }
  done
}

@test "kp-review-phased: large external prompt via kp-redact completes within timeout" {
  phased_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  export KP_REVIEW_PHASED_MAX_FILE_BYTES=200000
  LARGE="${BATS_TEST_TMPDIR}/redact-payload-${BATS_TEST_NUMBER}"
  python3 -c 'import sys; sys.stdout.write("A"*102400)' >"$LARGE"
  export KP_GH_STUB_DIFF_PAYLOAD_FILE="$LARGE"
  run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --allow-external-tier
  [ "$status" -eq 0 ]
  [ "$(zcount)" -ge 1 ]
}

@test "kp-review-phased: KP_REVIEW_CLJ_REQUIRED=1 without tier-0 blocks before any harness call (#213)" {
  phased_env
  unset KP_SAGE_REMORA_DIR KP_SAGE_LICENSE_JWT_FILE KP_REVIEW_SKIP_CLJ
  export KP_REVIEW_CLJ_REQUIRED=1
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 1 ]
  [[ "$output" == *"KP_REVIEW_CLJ_REQUIRED=1 e tier-0 indisponível"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "phased exec exports provisional zero timeouts and records call seconds (#386)" {
  phased_env
  local report="${BATS_TEST_TMPDIR}/phased-calls-${BATS_TEST_NUMBER}.json"
  rm -f "$report"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ "$status" -eq 0 ]
  [ "$(zlog 0 header_timeout)" = "900s" ]
  [ "$(zlog 0 stream_idle_timeout)" = "900s" ]
  [ "$(zlog 1 header_timeout)" = "900s" ]
  [ "$(zlog 1 stream_idle_timeout)" = "900s" ]
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
calls = doc["calls"]
assert len(calls) >= 2
assert calls[0]["label"]
assert isinstance(calls[0]["secs"], int) and calls[0]["secs"] >= 0
assert calls[0]["skill_loaded"] is True
' "$report"
}

@test "phased exec keeps an operator-exported zero timeout (#386)" {
  phased_env
  export ZERO_RESPONSE_HEADER_TIMEOUT=270s
  export ZERO_STREAM_IDLE_TIMEOUT=42s
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zlog 0 header_timeout)" = "270s" ]
  [ "$(zlog 0 stream_idle_timeout)" = "42s" ]
}

@test "phased ladder aborts a tier that does not support tools (#376)" {
  phased_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-no-tools-${BATS_TEST_NUMBER}.json"
  python3 - <<'PY' >"$KP_REVIEW_MATRIX"
import json, os, pathlib
src = pathlib.Path(os.environ["KP_ROOT"]) / "templates/kp-review-phased/pr.json"
data = json.loads(src.read_text(encoding="utf-8"))
data["stages"] = [data["stages"][0]]
data["stages"][0].setdefault("batch", {})["max_files"] = 1
print(json.dumps(data))
PY
  export KP_REVIEW_LADDER_PROFILES="local-a,local-b"
  export KP_ZERO_STUB_NO_TOOLS_PROVIDER="local-a"
  export KP_ZERO_STUB_CLAIMS_BY_PROVIDER='{"local-b":"NO_CLAIMS"}'
  export KP_GH_STUB_FILES=$'modified\tREADME.md\nmodified\tb.txt'
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [[ "$output" == *"does not support tools"* ]]
  [[ "$output" == *"pulado (does not support tools)"* ]]
  [ "$(zlog 0 provider)" = "local-a" ]
  [ "$(zlog 1 provider)" = "local-b" ]
  [ "$(zlog 2 provider)" = "local-b" ]
  [ "$(zcount)" -eq 3 ]
}

@test "phased run fails closed when the required skill file is missing (#389)" {
  phased_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-noskill-${BATS_TEST_NUMBER}.json"
  printf '%s' '{"stages":[{"id":"cand","scope":"per_file","skill":"no-such-skill","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}' >"$KP_REVIEW_MATRIX"
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -ne 0 ]
  [[ "$output" == *"skill exigida ausente"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "phased exec hides ask_user and keeps skill (#393)" {
  phased_env
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zlog 0 -o)" = "stream-json" ]
  # PR matrix candidates row uses tools=none → exec carries skill only (keen-platypus#533 / 5.45).
  [ "$(zlog 0 --enabled-tools)" = "skill" ]
  [[ "$(zlog 0 --enabled-tools)" != *"ask_user"* ]]
  [[ "$(zlog 0 opts)" != *"allow-escalation"* ]]
  [ "$(zlog 0 --no-completion-gate)" = "True" ]
  [ "$(zlog 0 --tag)" = "kp-phased" ]
}

@test "phased second opinion of another family keeps a CONFIRMED verdict (#392)" {
  phased_env
  export KP_ZERO_STUB_PROVIDERS='{"providers":[{"name":"llama-active","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3.1","active":true},{"name":"qwen-idle","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3.5","active":false}]}'
  export KP_ZERO_STUB_CLAIMS='CLAIM|README.md:1|HIGH|serious claim'
  kp_run "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zcount)" -eq 4 ]
  [ "$(zlog 0 provider)" = "" ]
  [ "$(zlog 1 provider)" = "" ]
  [ "$(zlog 2 provider)" = "" ]
  [ "$(zlog 3 stage)" = "second" ]
  [ "$(zlog 3 provider)" = "qwen-idle" ]
  [[ "$output" == *"### Confirmed"* ]]
  [[ "$output" == *"confirmed 1"* ]]
  [[ "$output" != *"família do confirmador desconhecida"* ]]
  [[ "$output" != *"veredito não confirmado"* ]]
}

@test "A5.45-1: P=4 exec pool, 40 files, at most 7 candidates calls, overlapping, probe on, within 60 s" {
  phased_env
  export KP_REVIEW_PHASED_PARALLEL=4
  export KP_REVIEW_PHASED_DEADLINE_S=60 KP_REVIEW_PHASED_BUDGET_PCT=100 KP_REVIEW_PHASED_MAX_FILES=40
  # the probe on (test_helper turns it off for every other test): it is job 0 of the pool (D5.45-20)
  export KP_REVIEW_PHASED_PROBE=1
  # a fixed latency on every call of the one tier, so calls that overlap are visible in the stub log
  export KP_REVIEW_LADDER_PROFILES="local-a" KP_ZERO_STUB_SLEEP_PROVIDER="local-a" KP_ZERO_STUB_SLEEP_S=2
  # every file is clean, answered in the batch format of contract 12: one NO_CLAIMS|<file> line per file
  local i files="" claims=""
  for i in $(seq -w 1 40); do
    files+="modified\tsrc/f${i}.sh\n"
    claims+="NO_CLAIMS|src/f${i}.sh\\n"
  done
  export KP_GH_STUB_FILES="${files%\\n}"
  export KP_ZERO_STUB_CLAIMS="${claims%\\n}"
  local report="${BATS_TEST_TMPDIR}/a545-1-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
cand = [r for r in rows if r["stage"] == "candidates"]
# 40 files in batches: one call per batch, never one per file; the cap is ceil(40 / 6) = 7
assert 2 <= len(cand) <= 7, len(cand)
probe = [r for r in rows if r["skill_line"].startswith("Responda só com a palavra OK.")]
assert len(probe) == 1, [r["skill_line"] for r in rows]
# concurrency: each call sleeps 2 s, so candidates calls that start within 1.5 s of each other overlapped
starts = sorted(r["t"] for r in cand)
peak = max(sum(1 for t in starts if s <= t < s + 1.5) for s in starts)
assert peak >= 3, starts
' "$KP_ZERO_STUB_LOG"
  [ "$status" -eq 0 ]
  [ -s "$report" ]
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["budget"]["parallel"] == 4, doc.get("budget")
out = doc.get("outcome", {}).get("llm", {})
assert out.get("state") == "complete", out
' "$report"
}
