#!/usr/bin/env bats

load test_helper

@test "regression #89: subject_type+line together always 422" {
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-stub.log"
  export KP_GH_STUB_PR_FILE="scan-target.sh"
  : >"$KP_GH_STUB_LOG"

  local scan_target="${BATS_TEST_TMPDIR}/scan-target.sh"
  printf '#!/usr/bin/env bash\necho ok\n' >"$scan_target"
  chmod +x "$scan_target"

  kp_run "$KP_BIN/kp-code-review-pr-comment" \
    --pr 1 --repo DataBoar/example \
    --path scan-target.sh --line 1 \
    --target "$scan_target"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Review comment publicado"* ]]
  [[ -f "$KP_GH_STUB_LOG" ]]
  grep -q 'POST_FIELD:side=RIGHT' "$KP_GH_STUB_LOG"
  grep -q 'POST_FIELD:line=1' "$KP_GH_STUB_LOG"
  grep -q 'POST_FIELD:path=scan-target.sh' "$KP_GH_STUB_LOG"
  grep -q 'POST_FIELD:body=### Keen Platypus — PR review (advisory)' "$KP_GH_STUB_LOG"
  if grep -q 'não instalado' "$KP_GH_STUB_LOG"; then
    grep -q 'Cobertura:' "$KP_GH_STUB_LOG"
    python3 -c 'import os; t=open(os.environ["KP_GH_STUB_LOG"],encoding="utf-8").read(); c=t.find("Cobertura:"); d=t.find("<details>"); assert 0<=c<d'
  fi
  ! grep -qi 'greptile' "$KP_GH_STUB_LOG"
  ! grep -q 'POST_FIELD:subject_type=' "$KP_GH_STUB_LOG"
}
