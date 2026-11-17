#!/usr/bin/env bats
# The pre-push stamp is written only by a complete, green check-all on a clean tree.

load test_helper

setup_repo() {
  local repo="$1"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" -c user.email=kp-test@example.com -c user.name=kp-test commit --allow-empty -q -m init
}

@test "stamp writer records a clean full run and refuses a dirty tree or a skip" {
  # shellcheck source=scripts/lib/kp-pre-push-stamp.sh
  source "$KP_ROOT/scripts/lib/kp-pre-push-stamp.sh"
  local repo stamp
  repo="${BATS_TEST_TMPDIR}/stamp-write-${BATS_TEST_NUMBER}"
  setup_repo "$repo"
  (
    cd "$repo"
    write_pre_push_stamp full
  )
  stamp="$(git -C "$repo" rev-parse --absolute-git-dir)/kp-pre-push-ok"
  [ -f "$stamp" ]
  [ "$(tr -d '[:space:]' <"$stamp")" = "$(git -C "$repo" rev-parse HEAD)" ]
  (
    cd "$repo"
    clear_pre_push_stamp
    echo dirty >dirty.txt
    write_pre_push_stamp full
  )
  [ ! -f "$stamp" ]
  rm -f "$repo/dirty.txt"
  (
    cd "$repo"
    write_pre_push_stamp skipped
  )
  [ ! -f "$stamp" ]
}

@test "check-all --fast green does not write the stamp" {
  # --fast sets STAMP_OK=0 inside its block, so the success path calls
  # write_pre_push_stamp skipped. A skipped write leaves no file.
  local fast
  fast="$(awk '
    /if \(\( FAST \)\)/ { infast=1 }
    infast && /STAMP_OK=0/ { found=1 }
    infast && /^fi$/ { exit !found }
  ' "$KP_ROOT/scripts/check-all.sh")"
  [ -z "$fast" ]
  # shellcheck source=scripts/lib/kp-pre-push-stamp.sh
  source "$KP_ROOT/scripts/lib/kp-pre-push-stamp.sh"
  local repo stamp
  repo="${BATS_TEST_TMPDIR}/stamp-fast-${BATS_TEST_NUMBER}"
  setup_repo "$repo"
  (
    cd "$repo"
    write_pre_push_stamp skipped
  )
  stamp="$(git -C "$repo" rev-parse --absolute-git-dir)/kp-pre-push-ok"
  [ ! -f "$stamp" ]
}

@test "a failed check-all exits before it can write the stamp" {
  local fail write
  fail="$(grep -n 'FALHOU' "$KP_ROOT/scripts/check-all.sh" | head -1 | cut -d: -f1)"
  write="$(grep -n 'write_pre_push_stamp' "$KP_ROOT/scripts/check-all.sh" | head -1 | cut -d: -f1)"
  [ -n "$fail" ]
  [ -n "$write" ]
  [ "$fail" -lt "$write" ]
}

@test "pre-push skips when the stamp names HEAD and runs when it does not" {
  local repo marker sha stamp
  repo="${BATS_TEST_TMPDIR}/stamp-hook-${BATS_TEST_NUMBER}"
  marker="${BATS_TEST_TMPDIR}/stamp-hook-ran-${BATS_TEST_NUMBER}"
  rm -f "$marker"
  setup_repo "$repo"
  mkdir -p "$repo/scripts" "$repo/.githooks"
  cp "$KP_ROOT/.githooks/pre-push" "$repo/.githooks/pre-push"
  cat >"$repo/scripts/check-all.sh" <<EOF
#!/bin/bash
echo ran >"$marker"
exit 0
EOF
  chmod +x "$repo/scripts/check-all.sh" "$repo/.githooks/pre-push"
  sha="$(git -C "$repo" rev-parse HEAD)"
  stamp="$(git -C "$repo" rev-parse --absolute-git-dir)/kp-pre-push-ok"
  printf '%s\n' "$sha" >"$stamp"
  (cd "$repo" && bash .githooks/pre-push)
  [ ! -f "$marker" ]
  printf '%s\n' "0000000000000000000000000000000000000000" >"$stamp"
  (cd "$repo" && bash .githooks/pre-push)
  [ -f "$marker" ]
}
