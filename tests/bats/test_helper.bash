# Shared helpers for Keen Platypus hermetic bin/kp-* tests (issue #80).
# shellcheck shell=bash
# SC2154 — bats `run` assigns $status, $output, and $stderr for assertion helpers.

bats_require_minimum_version 1.5.0

kp_bats_common_setup() {
  # A git hook (pre-push runs check-all --fast) exports GIT_DIR, GIT_INDEX_FILE and friends, and they override
  # `git -C <dir>`: a test that runs git in a temporary directory would then hit the REAL repository. Never inherit them.
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  # BATS_TEST_DIRNAME = tests/bats
  local _root
  _root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export KP_ROOT="$_root"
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
  # 5.45: hermetic suites keep P=1 until dedicated A5.45-* exercises the exec pool (default --pr is 4).
  export KP_REVIEW_PHASED_PARALLEL=1
  export KP_HEALTH_STATE_DIR="${BATS_TMPDIR}/kp-health-state"
  mkdir -p "$KP_HEALTH_STATE_DIR"
  if git -C "$KP_ROOT" rev-parse HEAD >/dev/null 2>&1; then
    local _head
    _head="$(git -C "$KP_ROOT" rev-parse HEAD)"
    export KP_GH_STUB_HEAD_REF="$_head"
  fi
  # Host shells often export an absolute KP_HARNESS_CMD (zero-phased stub path). ResolveHarnessExe
  # accepts absolute paths and bypasses hermetic PATH stubs (#533).
  if [[ -n "${KP_HARNESS_CMD:-}" && "${KP_HARNESS_CMD}" == /* ]]; then
    export KP_BATS_SAVED_ABSOLUTE_HARNESS_CMD="$KP_HARNESS_CMD"
    unset KP_HARNESS_CMD
  fi
}

kp_bats_skills_lock_sync() {
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-all-matching.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  python3 - <<PY
import hashlib, json, pathlib
root = pathlib.Path("${KP_ROOT}") / "skills"
lock = {}
for skill_dir in sorted(root.iterdir()):
    skill_md = skill_dir / "SKILL.md"
    if not skill_md.is_file():
        continue
    digest = hashlib.sha256(skill_md.read_bytes()).hexdigest()
    lock[skill_dir.name] = {"source": "bats", "hash": f"sha256:{digest}"}
pathlib.Path("${KP_HEALTH_ZERO_SKILLS_LOCK}").write_text(json.dumps(lock))
PY
}

setup() {
  kp_bats_common_setup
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
  # shellcheck disable=SC2154
  [ "$status" -eq 1 ]
  # shellcheck disable=SC2154
  [[ "$output$stderr" == *"REJEITADO"* ]]
}
