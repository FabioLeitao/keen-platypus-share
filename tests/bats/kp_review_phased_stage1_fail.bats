#!/usr/bin/env bats
# Stage 1 kp-code-review failures must surface tool, rc, and stderr (not silent exit 1).

load test_helper

phased_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-phased-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_REVIEW_ROOT="${KP_ROOT}"
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-phased-${BATS_TEST_NUMBER}.log"
  : >"$KP_GH_STUB_LOG"
  export KP_GH_STUB_PR_FILE="README.md"
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-phased-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_REVIEW_LADDER_PROFILES KP_REVIEW_LADDER_ALLOW_EXTERNAL KP_REVIEW_MATRIX \
    KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_FAIL_PROVIDER KP_GH_STUB_DIFF_FAIL \
    KP_REVIEW_CLJ_STUB_VERDICT ZERO_PROVIDER KP_GH_STUB_FILES KP_GH_STUB_FILES_FAIL \
    KP_GH_STUB_DIFF_PAYLOAD_FILE
}

@test "kp-review-phased reports stage 1 kp-code-review failure (rc and stderr)" {
  phased_env
  local stub
  stub="${BATS_TEST_TMPDIR}/kp-cr-211-${BATS_TEST_NUMBER}"
  cat >"$stub" <<'EOF'
#!/bin/sh
echo "cthreads regression stub" >&2
exit 211
EOF
  chmod +x "$stub"
  export KP_CODE_REVIEW_BIN="$stub"
  native="${KP_ROOT}/fpc/kp-review-phased/kp_review_phased"
  [[ -x "$native" ]] || skip "rebuild fpc/kp-review-phased (scripts/build-native-bins.sh)"
  kp_run "$native" --pr 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"kp-code-review"* ]]
  [[ "$output$stderr" == *"rc=211"* ]]
  [[ "$output$stderr" == *"cthreads regression stub"* ]]
  [[ "$output$stderr" == *"README.md"* ]]
}
