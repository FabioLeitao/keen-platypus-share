#!/usr/bin/env bats

load test_helper

review_tier0_env_setup() {
  unset KP_REVIEW_SKIP_CLJ KP_REVIEW_CLJ_REQUIRED KP_REVIEW_CLJ_STUB_VERDICT
  export XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/kp-review-tier0-xdg"
  mkdir -p "${XDG_CONFIG_HOME}/databoar"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_REMORA_DIR="${BATS_TEST_TMPDIR}/fake-remora-dir"
  mkdir -p "$KP_SAGE_REMORA_DIR"
  export KP_REVIEW_CLJ_STUB_VERDICT=monitor
}

@test "kp-review-clj-tier0: monitor verdict resolves without LLM escalate flag" {
  review_tier0_env_setup
  local payload
  payload=$(jq -nc --arg s "ruff: ok" '{scanner_text:$s, pr_number:"1", pr_repo:"DataBoar/example"}')
  run --separate-stderr bash -c '"$@"' bash "$KP_BIN/kp-review-clj-tier0" <<<"$payload"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.escalate_llm == false' >/dev/null
  echo "$output" | jq -e '.tier0_source == "remora"' >/dev/null
}

@test "kp-review-clj-tier0: escalate verdict keeps escalate_llm true" {
  review_tier0_env_setup
  export KP_REVIEW_CLJ_STUB_VERDICT=escalate
  local payload
  payload=$(jq -nc --arg s "semgrep: finding" '{scanner_text:$s}')
  run --separate-stderr bash -c '"$@"' bash "$KP_BIN/kp-review-clj-tier0" <<<"$payload"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.escalate_llm == true' >/dev/null
}

@test "kp-review refuses a bare path before tier-0 (#390)" {
  review_tier0_env_setup
  export HOME="${BATS_TEST_TMPDIR}/kp-review-home-tier0"
  mkdir -p "$HOME"
  local target="${BATS_TEST_TMPDIR}/review-target-tier0.sh"
  printf '#!/usr/bin/env bash\necho ok\n' >"$target"
  chmod +x "$target"
  kp_run_stdout "$KP_BIN/kp-review" "$target" --profile stub-profile
  [ "$status" -eq 2 ]
  [[ "${output}${stderr}" == *"prompt único foi aposentada"* ]]
  [[ "${output}${stderr}" != *"julgamento via zero"* ]]
}
