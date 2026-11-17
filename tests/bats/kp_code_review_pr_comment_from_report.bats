#!/usr/bin/env bats

load test_helper

@test "phased report inline dry-run and in_diff refusal" {
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-from-report.log"
  : >"$KP_GH_STUB_LOG"

  local report="${BATS_TEST_TMPDIR}/report.json"
  cp "$KP_ROOT/fpc/tests/testdata/phased_report_pr_comment.json" "$report"

  local dry_out="${BATS_TEST_TMPDIR}/dry-run.out"
  "$KP_ROOT/fpc/kp-code-review-pr-comment/kp_code_review_pr_comment" \
    --from-report "$report" --finding claim-1 --dry-run >"$dry_out" 2>&1
  [ "$?" -eq 0 ]
  grep -q 'TARGET: databoar/example#1 scan-target.sh:1' "$dry_out"
  grep -q 'KP revisão faseada' "$dry_out"
  ! grep -q 'POST_FIELD:' "$KP_GH_STUB_LOG"

  run ! "$KP_ROOT/fpc/kp-code-review-pr-comment/kp_code_review_pr_comment" \
    --from-report "$report" --finding claim-2
  [[ "$output" == *"fora do diff"* ]]
  ! grep -q 'POST_FIELD:' "$KP_GH_STUB_LOG"
}
