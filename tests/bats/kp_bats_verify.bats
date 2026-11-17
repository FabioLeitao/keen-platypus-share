#!/usr/bin/env bats
# run-kp-tests.sh must fail when bats did not really run the suite. A `bats` on PATH
# that is a stub (`exit 0`) used to pass the hermetic gate with "0s wall time".

load test_helper

verify() {
  kp_run bash -c 'source "$1/scripts/lib/kp-bats-verify.sh" && kp_bats_verify_tap "$2"' _ "$KP_ROOT" "$1"
}

tap_file() {
  local f="${BATS_TEST_TMPDIR}/kp-bats-verify-${BATS_TEST_NUMBER}.tap"
  printf '%b' "$1" >"$f"
  printf '%s' "$f"
}

@test "kp_bats_verify_tap accepts a complete TAP run with ok, not ok and skip lines" {
  local f
  f="$(tap_file '1..3\nok 1 first\nnot ok 2 second\nok 3 third # skip no tshark\n')"
  verify "$f"
  [ "$status" -eq 0 ]
}

@test "kp_bats_verify_tap refuses an empty output, the signature of a stub bats" {
  local f
  f="$(tap_file '')"
  verify "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not run the suite"* ]]
}

@test "kp_bats_verify_tap refuses a plan with no results" {
  local f
  f="$(tap_file '1..5\n')"
  verify "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not run the suite"* ]]
}

@test "kp_bats_verify_tap refuses an empty plan" {
  local f
  f="$(tap_file '1..0\n')"
  verify "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not run the suite"* ]]
}

@test "kp_bats_verify_tap refuses a run that executed fewer tests than it planned" {
  local f
  f="$(tap_file '1..3\nok 1 first\nok 2 second\n')"
  verify "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"planned 3"* ]]
  [[ "$output" == *"ran 2"* ]]
}

@test "kp_bats_verify_tap refuses a missing file" {
  verify "${BATS_TEST_TMPDIR}/kp-bats-verify-does-not-exist.tap"
  [ "$status" -eq 1 ]
  [[ "$output" == *"did not run the suite"* ]]
}

verify_exit() {
  kp_run bash -c 'source "$1/scripts/lib/kp-bats-verify.sh" && kp_bats_verify_exit "$2" "$3"' _ "$KP_ROOT" "$1" "$2"
}

@test "kp_bats_verify_exit refuses an exit code 0 when the TAP output holds a failed test" {
  local f
  f="$(tap_file '1..2\nok 1 first\nnot ok 2 second\n')"
  verify_exit 0 "$f"
  [ "$status" -eq 1 ]
  [[ "$output" == *"exited 0"* ]]
  [[ "$output" == *"1 failed"* ]]
}

@test "kp_bats_verify_exit accepts an exit code 0 when every test passed" {
  local f
  f="$(tap_file '1..2\nok 1 first\nok 2 second # skip no tshark\n')"
  verify_exit 0 "$f"
  [ "$status" -eq 0 ]
}

@test "kp_bats_verify_exit leaves a non-zero bats exit code to the caller" {
  local f
  f="$(tap_file '1..2\nok 1 first\nnot ok 2 second\n')"
  verify_exit 1 "$f"
  [ "$status" -eq 0 ]
}
