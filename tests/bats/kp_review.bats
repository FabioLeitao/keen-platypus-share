#!/usr/bin/env bats

load test_helper

# The single-prompt kp-review is retired (keen-platypus#390). These tests fail
# if a bare path reaches the harness again. ReviewAnswerSane stays in TTestKpReview.

phased_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-review-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-review-${BATS_TEST_NUMBER}.log"
  : >"$KP_GH_STUB_LOG"
  export KP_GH_STUB_PR_FILE="README.md"
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-review-alias-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_REVIEW_LADDER_PROFILES KP_REVIEW_MATRIX KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT \
    ZERO_RESPONSE_HEADER_TIMEOUT ZERO_STREAM_IDLE_TIMEOUT
}

zcount() {
  python3 -c 'import sys; print(sum(1 for l in open(sys.argv[1]) if l.strip()))' "$KP_ZERO_STUB_LOG"
}

@test "kp-review --help names the phased command (#390)" {
  kp_run "$KP_BIN/kp-review" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"uso: kp-review-phased"* ]]
  [[ "$output" != *"informe um path"* ]]
}

@test "kp-review with no arguments is usage exit 2 (#390)" {
  phased_env
  kp_run "$KP_BIN/kp-review"
  [ "$status" -eq 2 ]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review refuses a bare path and does not call the harness (#390)" {
  phased_env
  local target="${BATS_TEST_TMPDIR}/review-target-${BATS_TEST_NUMBER}.sh"
  printf '#!/usr/bin/env bash\necho ok\n' >"$target"
  chmod +x "$target"
  kp_run "$KP_BIN/kp-review" "$target"
  [ "$status" -eq 2 ]
  [[ "$output" == *"prompt único foi aposentada"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review --pr --repo is the phased ladder (#390)" {
  phased_env
  kp_run "$KP_BIN/kp-review" --pr 1 --repo DataBoar/keen-platypus --diff-only
  [ "$status" -eq 0 ]
  [ "$(zcount)" -ge 1 ]
}

@test "zero-review refuses a model and a prompt (#390)" {
  phased_env
  kp_run "$KP_BIN/zero-review" "stub-model:latest" "$HOME" "review this"
  [ "$status" -eq 2 ]
  [[ "$output" == *"prompt único foi aposentada"* ]]
  [ "$(zcount)" -eq 0 ]
}
