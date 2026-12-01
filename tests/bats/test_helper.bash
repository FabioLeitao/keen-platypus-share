# Shared helpers for Keen Platypus hermetic bin/kp-* tests (issue #80).

bats_require_minimum_version 1.5.0

setup() {
  # A git hook (pre-push runs check-all --fast) exports GIT_DIR, GIT_INDEX_FILE and friends, and they override
  # `git -C <dir>`: a test that runs git in a temporary directory would then hit the REAL repository. Never inherit them.
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  # BATS_TEST_DIRNAME = tests/bats
  export KP_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export KP_BIN="${KP_ROOT}/bin"
  export KP_FIXTURE_ROOT="${KP_ROOT}/tests/fixtures"
  export KP_STUB_PATH="${KP_FIXTURE_ROOT}/bin-stubs"
  export KP_LINT_STUB_PATH="${KP_FIXTURE_ROOT}/bin-stubs-lint"
  export KP_TEST_FIXTURE_ROOT="${KP_FIXTURE_ROOT}"
  export PATH="${KP_STUB_PATH}:${KP_BIN}:${PATH}"
  export KP_TEST_STUB_SLEEP=0
  export KP_NO_STALE_WARN=1
  # 5.24/5.25: a sonda do tier 1, o disjuntor (N alto) e o historico do autodiagnostico ficam desligados no
  # setup comum; so os testes dessas tarefas ligam o que querem.
  export KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_PHASED_BREAKER_N=100
  export KP_REVIEW_PHASED_HISTORY=off
  export KP_HEALTH_STATE_DIR="${BATS_TMPDIR}/kp-health-state"
  mkdir -p "$KP_HEALTH_STATE_DIR"
  if git -C "$KP_ROOT" rev-parse HEAD >/dev/null 2>&1; then
    export KP_GH_STUB_HEAD_REF="$(git -C "$KP_ROOT" rev-parse HEAD)"
  fi
}

kp_run() {
  # Always invoke real binaries by path (avoids shell function shadowing).
  run "$@"
}

# bats `run` appends stderr to $output. The harness receipt and the kp-otel
# export line ("kp-otel: span exportado …") are stderr after a clean JSON
# stdout (xxd on kp-health --json, PR #354). JSON assertions must read stdout only.
kp_run_stdout() {
  run --separate-stderr "$@"
}

# CI bats job has no pipx ruff/bandit/shellcheck; hermetic stubs exercise real gate wiring.
kp_lint_gate_path() {
  export PATH="${KP_LINT_STUB_PATH}:${PATH}"
}

kp_clone_test_repo() {
  local dest="$1"
  git clone -q "$KP_ROOT" "$dest"
}

reset_stub_logs() {
  export KP_CURL_STUB_LOG="${BATS_TEST_TMPDIR}/kp-curl-stub.log"
  : >"$KP_CURL_STUB_LOG"
}

assert_rejects_target() {
  local bin="$1"
  local bad_target="$2"
  kp_run "$KP_BIN/$bin" "$bad_target"
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"REJEITADO"* ]]
}
