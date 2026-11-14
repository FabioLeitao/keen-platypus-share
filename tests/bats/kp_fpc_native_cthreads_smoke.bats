#!/usr/bin/env bats
# Every FPC native linked against fpc/common (kpcommon) must load cthreads in the PROGRAM uses
# clause — otherwise TProcessStdinPump dies with runtime error 211 (#302).

load test_helper

fpc_native() {
  local dir="$1" bin="$2"
  echo "${KP_ROOT}/fpc/${dir}/${bin}"
}

assert_no_cthreads_runtime() {
  local label="$1"
  [ "$status" -ne 211 ] || {
    echo "rc=211 from $label" >&2
    echo "$output$stderr" >&2
    return 1
  }
  [[ "$output$stderr" != *"cthreads was initialized"* ]]
  [[ "$output$stderr" != *"Runtime error 211"* ]]
}

@test "FPC natives: kp-code-review on a real file (stdin pump path via child tools)" {
  local native sample
  native="$(fpc_native kp-code-review kp_code_review)"
  [[ -x "$native" ]] || skip "rebuild fpc/kp-code-review"
  sample="${KP_ROOT}/README.md"
  kp_run "$native" "$sample"
  assert_no_cthreads_runtime "kp-code-review"
}

@test "FPC natives: kp-health fast slice" {
  local native
  native="$(fpc_native kp-health kp_health)"
  [[ -x "$native" ]] || skip "rebuild fpc/kp-health"
  kp_run "$native" --fast
  assert_no_cthreads_runtime "kp-health --fast"
}

@test "FPC natives: kp-validate usage (no 211 on startup)" {
  local native
  native="$(fpc_native kp-validate kp_validate)"
  [[ -x "$native" ]] || skip "rebuild fpc/kp-validate"
  kp_run "$native"
  assert_no_cthreads_runtime "kp-validate"
  [ "$status" -eq 1 ]  # kp-validate usage exit is 1 (authoritative kp_validate.bats), not 211: cthreads ok
}

@test "FPC natives: kp-review phased matrix missing is usage not 211" {
  local native
  native="$(fpc_native kp-review-phased kp_review_phased)"
  [[ -x "$native" ]] || skip "rebuild fpc/kp-review-phased"
  kp_run "$native" --pr 1 --repo DataBoar/keen-platypus
  assert_no_cthreads_runtime "kp-review-phased"
}

@test "FPC natives: remaining kpcommon-linked tools via bin dispatch" {
  local tool native out
  # dir:bin:argv... (exercise at least one invocation per native; kp-code-review covered above)
  local cases=(
    "kp-harness-setup:kp_harness_setup:--help"
    "kp-layer-a:kp_layer_a:--help"
    "kp-stage45:kp_stage45:--help"
    "kp-passive-recon:kp_passive_recon:--help"
    "kp-deep-test:kp_deep_test:--help"
    "kp-sage-triage:kp_sage_triage:--help"
    "kp-lynx-query:kp_lynx_query:--help"
    "kp-review:kp_review:--help"
    "kp-review-clj-tier0:kp_review_clj_tier0:"
    "kp-recon-export:kp_recon_export:"
    "kp-recon-export-audience:kp_recon_export_audience:"
    "kp-code-review-pr-comment:kp_code_review_pr_comment:--help"
    "zero-review:zero_review:"
  )
  for row in "${cases[@]}"; do
    IFS=: read -r dir bin args <<<"$row"
    native="$(fpc_native "$dir" "$bin")"
    [[ -x "$native" ]] || skip "missing $native (run scripts/build-native-bins.sh)"
    if [[ -n "$args" ]]; then
      kp_run "$native" $args
    else
      kp_run "$native"
    fi
    assert_no_cthreads_runtime "$dir/$bin"
  done
}

@test "bin/kp-code-review dispatches rebuilt native without cthreads 211" {
  export KP_CODE_REVIEW_BIN="$(fpc_native kp-code-review kp_code_review)"
  [[ -x "$KP_CODE_REVIEW_BIN" ]] || skip "rebuild fpc/kp-code-review"
  kp_run "$KP_BIN/kp-code-review" "${KP_ROOT}/README.md"
  assert_no_cthreads_runtime "bin/kp-code-review"
}
