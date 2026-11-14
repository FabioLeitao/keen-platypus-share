#!/usr/bin/env bats

load test_helper

@test "fpc natives print kp-build on a bare --version (#227)" {
  local outdir="${BATS_TEST_TMPDIR}/fpc-exe"
  local unitdir="${BATS_TEST_TMPDIR}/fpc-units"
  local incdir="${BATS_TEST_TMPDIR}/inc"
  local pair dir bin
  local -a pairs=(
    kp-harness-setup:kp_harness_setup
    kp-health:kp_health
    kp-doctor:kp_doctor
    kp-status:kp_status
    zero-review:zero_review
    kp-layer-a:kp_layer_a
    kp-stage45:kp_stage45
    kp-passive-recon:kp_passive_recon
    kp-deep-test:kp_deep_test
    kp-sage-triage:kp_sage_triage
    kp-lynx-query:kp_lynx_query
    kp-review:kp_review
    kp-review-phased:kp_review_phased
    kp-review-clj-tier0:kp_review_clj_tier0
    kp-recon-export:kp_recon_export
    kp-recon-export-audience:kp_recon_export_audience
    kp-code-review:kp_code_review
    kp-code-review-pr-comment:kp_code_review_pr_comment
    kp-validate:kp_validate
  )
  mkdir -p "$outdir" "$unitdir" "$incdir"
  cp "$KP_ROOT/fpc/common/kpbuildstamp.pas" "$incdir/kpbuildstamp.pas"
  printf '%s\n' 'const' "  KpBuildCommit = 'abc123def456';" "  KpBuildDirty = 'false';" >"$incdir/kpbuildstamp.inc"
  for pair in "${pairs[@]}"; do
    dir="${pair%%:*}"
    bin="${pair##*:}"
    grep -q 'KpHaltIfBuildStampRequested' "$KP_ROOT/fpc/$dir/${bin}.pas"
    (
      cd "$KP_ROOT/fpc/$dir"
      fpc -Mobjfpc -Scghi -O1 -Fu"$incdir" -Fu"$KP_ROOT/fpc/common" -FU"$unitdir" -FE"$outdir" -dKP_BUILD_STAMP "${bin}.pas"
    )
    run "$outdir/$bin" --version
    [ "$status" -eq 0 ]
    [ "$output" = "kp-build abc123def456 dirty=false" ]
  done
}
