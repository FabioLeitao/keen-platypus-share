#!/usr/bin/env bats
# PSScriptAnalyzer path must not be interpolated into pwsh -Command (#290).

load test_helper

setup() {
  export KP_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export KP_BIN="${KP_ROOT}/bin"
  work="${BATS_TEST_TMPDIR}/kp-cr-pssa-${BATS_TEST_NUMBER}"
  rm -rf "$work"
  mkdir -p "$work"
  stub_root="$(cd "${BATS_TEST_DIRNAME}/../fixtures/bin-stubs" && pwd)"
  export KP_PWSA_STUB_LOG="${work}/pwsh.log"
  : >"$KP_PWSA_STUB_LOG"
  export PATH="${stub_root}:${KP_LINT_STUB_PATH}:${KP_STUB_PATH}:${KP_BIN}:${PATH}"
  # Prefer logging stub over any real pwsh on PATH.
  ln -sf "${stub_root}/pwsh-pssa-log" "${work}/pwsh"
  export PATH="${work}:${PATH}"
}

@test "regression #290: PSSA target with U+2019 is passed via KP_PSSA_TARGET only" {
  local unicode_script target log_body
  unicode_script=$'x\u2019payload.ps1'
  target="${work}/${unicode_script}"
  printf '# stub\n' >"$target"
  PATH="${work}:${KP_LINT_STUB_PATH}:${KP_STUB_PATH}:${KP_BIN}:${PATH}" \
    kp_run "$KP_BIN/kp-code-review" "$target"
  [ "$status" -eq 0 ]
  log_body="$(cat "$KP_PWSA_STUB_LOG")"
  [[ "$log_body" == *"KP_PSSA_TARGET=${target}"* ]]
  [[ "$(grep '^argv=' "$KP_PWSA_STUB_LOG")" != *"$unicode_script"* ]]
}

@test "regression #290: PSSA target with ASCII apostrophe still runs via KP_PSSA_TARGET" {
  local target log_body
  target="${work}/foo'bar.ps1"
  printf '# stub\n' >"$target"
  PATH="${work}:${KP_LINT_STUB_PATH}:${KP_STUB_PATH}:${KP_BIN}:${PATH}" \
    kp_run "$KP_BIN/kp-code-review" "$target"
  [ "$status" -eq 0 ]
  log_body="$(cat "$KP_PWSA_STUB_LOG")"
  [[ "$log_body" == *"KP_PSSA_TARGET=${target}"* ]]
  [[ "$(grep '^argv=' "$KP_PWSA_STUB_LOG")" != *"foo'bar"* ]]
}
