#!/usr/bin/env bats
# keen-platypus#461 (5.2), #463 (5.3): a test run must not leave anything in the
# temp dir. scripts/run-kp-tests.sh runs the whole suite under kp_run_tmp_hygiene
# (scripts/lib/kp-tmp-hygiene.sh), in a TMPDIR of its own, and fails listing every
# name left at its top. These cases prove that detector on control fixtures.
# No `load test_helper`: its setup creates kp-health-state in the real BATS_TMPDIR.

bats_require_minimum_version 1.5.0

setup() {
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  KP_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  # shellcheck source=scripts/lib/kp-bats-verify.sh
  source "$KP_ROOT/scripts/lib/kp-bats-verify.sh"
  # shellcheck source=scripts/lib/kp-tmp-hygiene.sh
  source "$KP_ROOT/scripts/lib/kp-tmp-hygiene.sh"
}

# inner_bats FILE: runs FILE in a fresh bats, without the outer bats' BATS_*
# variables, so its BATS_TMPDIR comes from TMPDIR as in run-kp-tests.sh.
# Inside a test, PATH starts with bats' libexec, whose `bats` needs BATS_ROOT.
inner_bats() {
  local bats_bin="${BATS_ROOT}/bin/bats" path="${BATS_SAVED_PATH:-$PATH}"
  local -a clean=()
  local _bv
  for _bv in $(compgen -e | grep '^BATS_'); do clean+=(-u "$_bv"); done
  env "${clean[@]}" PATH="$path" "$bats_bin" --formatter tap "$1"
}

# bats_twice FILE: runs FILE twice in one sandbox. Fails naming the run and every
# entry it left (any name but the tolerated one); also fails when the inner run
# fails or runs no test (a broken setup_file is not "0 leaks").
bats_twice() {
  local file="$1" sb run tap left
  sb="$(mktemp -d "${BATS_TEST_TMPDIR}/sandbox.XXXXXX")"
  for run in 1 2; do
    tap="${BATS_TEST_TMPDIR}/run-${run}.tap"
    if ! TMPDIR="$sb" inner_bats "$file" >"$tap" 2>&1; then
      echo "$(basename "$file"): a execução ${run} falhou"
      tail -n 20 "$tap"
      return 2
    fi
    kp_bats_verify_tap "$tap" || return 2
    left="$(kp_tmp_hygiene_left "$sb")"
    if [[ -n "$left" ]]; then
      echo "$(basename "$file"): a execução ${run} deixou $(wc -l <<<"$left") entradas:"
      echo "$left"
      return 1
    fi
  done
}

@test "control: the detector sees a file that leaks a kp-* dir on purpose (#461)" {
  run bats_twice "$KP_ROOT/tests/fixtures/tmp-hygiene/leaky.bats"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a execução 1 deixou 1 entradas:"* ]]
  [[ "$output" == *"kp-hygiene-leak-"* ]]
}

@test "kp_run_tmp_hygiene fails naming every entry a command leaves, any name (#461, #463)" {
  run kp_run_tmp_hygiene probe bash -c 'mkdir "$TMPDIR/kp-probe-leak"; : >"$TMPDIR/other"; : >"$TMPDIR/.dot"'
  [ "$status" -eq 1 ]
  [[ "$output" == *"probe: 3 entradas ficaram no TMPDIR"* ]]
  [[ "$output" == *"  kp-probe-leak"* ]]
  [[ "$output" == *"  other"* ]]
  [[ "$output" == *"  .dot"* ]]
}

@test "kp_run_tmp_hygiene keeps the command's failure and still removes its dir (#461)" {
  local base="${BATS_TEST_TMPDIR}/base"
  mkdir "$base"
  TMPDIR="$base" run kp_run_tmp_hygiene probe bash -c 'mkdir -p "$TMPDIR/kp-x/ro"; : >"$TMPDIR/kp-x/ro/f"; chmod a-w "$TMPDIR/kp-x/ro"; exit 7'
  [ "$status" -eq 7 ]
  [[ "$output" == *"  kp-x"* ]]
  [ -z "$(ls -A "$base")" ]
}

@test "kp_run_tmp_hygiene passes a clean command (#461)" {
  run kp_run_tmp_hygiene probe bash -c ': >"$TMPDIR/kp-file"; rm "$TMPDIR/kp-file"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "kp_run_tmp_hygiene points TMP and TEMP at its dir too, as FPC GetTempDir reads them first (#461)" {
  run env TEMP=/nonexistent-temp TMP=/nonexistent-tmp bash -c \
    'source "$1"; kp_run_tmp_hygiene probe bash -c '\''[[ "$TEMP" == "$TMPDIR" && "$TMP" == "$TMPDIR" ]] || { echo "TEMP=$TEMP TMP=$TMP TMPDIR=$TMPDIR"; exit 9; }'\''' _ "$KP_ROOT/scripts/lib/kp-tmp-hygiene.sh"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "D5.3-1 a bats file that leaves any name in its TMPDIR fails the detector with the list (#463)" {
  local base="${BATS_TEST_TMPDIR}/base"
  mkdir "$base"
  TMPDIR="$base" run kp_run_tmp_hygiene suite inner_bats "$KP_ROOT/tests/fixtures/tmp-hygiene/leaky-any.bats"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"suite: 3 entradas ficaram no TMPDIR"* ]]
  [[ "$output" == *"  .dot-leak"* ]]
  [[ "$output" == *"  plain-leak-dir"* ]]
  [[ "$output" == *"  plain-leak-file"* ]]
  [ -z "$(ls -A "$base")" ]
}

@test "D5.3-2 kp-health-state is the one tolerated name, declared once in the lib (#463)" {
  [ "${#KP_TMP_HYGIENE_FIXED[@]}" -eq 1 ]
  [ "${KP_TMP_HYGIENE_FIXED[0]}" = kp-health-state ]
  # No other script keeps its own copy of the exception.
  run grep -rl kp-health-state "$KP_ROOT/scripts"
  [ "$output" = "$KP_ROOT/scripts/lib/kp-tmp-hygiene.sh" ]
  # Nor does any bats file filter it out on its own.
  run grep -rlF -e "-name ${KP_TMP_HYGIENE_FIXED[0]}" "$KP_ROOT/tests"
  [ "$status" -eq 1 ]
}

@test "D5.3-3 kp-health-state does not grow: same entries after a second run (#463)" {
  local sb="${BATS_TEST_TMPDIR}/sb" first second
  mkdir "$sb"
  TMPDIR="$sb" inner_bats "$KP_ROOT/tests/fixtures/tmp-hygiene/health-state.bats" >"${BATS_TEST_TMPDIR}/1.tap" 2>&1
  kp_bats_verify_tap "${BATS_TEST_TMPDIR}/1.tap"
  first="$(cd "$sb" && find kp-health-state | LC_ALL=C sort)"
  TMPDIR="$sb" inner_bats "$KP_ROOT/tests/fixtures/tmp-hygiene/health-state.bats" >"${BATS_TEST_TMPDIR}/2.tap" 2>&1
  kp_bats_verify_tap "${BATS_TEST_TMPDIR}/2.tap"
  second="$(cd "$sb" && find kp-health-state | LC_ALL=C sort)"
  [ -n "$first" ]
  [ "$first" = "$second" ]
  run kp_tmp_hygiene_left "$sb"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "D5.3-4 run-kp-tests.sh runs bats under the detector, in a TMPDIR of its own (#463)" {
  local f="$KP_ROOT/scripts/run-kp-tests.sh"
  # bats 1.11 derives BATS_TMPDIR from TMPDIR: exporting BATS_TMPDIR never took effect.
  run grep -nE '^[[:space:]]*export BATS_TMPDIR' "$f"
  [ "$status" -eq 1 ]
  grep -qE 'kp_run_tmp_hygiene "run-kp-tests" run_suite' "$f"
}

@test "5.9 a mktemp -d that fails stops the detector: rc 1, a clear message, the command never runs (#471)" {
  local marker="${BATS_TEST_TMPDIR}/ran"
  TMPDIR="${BATS_TEST_TMPDIR}/nao-existe/sub" run kp_run_tmp_hygiene probe bash -c ': >"$1"' _ "$marker"
  [ "$status" -eq 1 ]
  [[ "$output" == *"mktemp -d falhou"* ]]
  [ ! -e "$marker" ]
}
