#!/usr/bin/env bats

load test_helper

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-baseline" && go build -o "${BATS_FILE_TMPDIR}/kp-baseline" ./cmd/kp-baseline)
}

setup() {
  KP_BASELINE="${BATS_FILE_TMPDIR}/kp-baseline"
  TESTDATA="$(cd "${BATS_TEST_DIRNAME}/../../go/kp-baseline/testdata" && pwd)"
  WORK="${BATS_TEST_TMPDIR}/kp-baseline-work"
  mkdir -p "$WORK"
}

@test "kp-baseline validate: baseline golden exits 0" {
  run "$KP_BASELINE" validate "$TESTDATA/baseline_valid.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"valid baseline"* ]]
}

@test "kp-baseline validate: suppressions golden exits 0" {
  run "$KP_BASELINE" validate "$TESTDATA/suppressions_valid.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"valid suppressions"* ]]
}

@test "kp-baseline: no args exits 2" {
  run "$KP_BASELINE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
}

@test "kp-baseline freeze: refuses overwrite without --force" {
  cp "$TESTDATA/baseline_valid.json" "$WORK/baseline.json"
  run "$KP_BASELINE" freeze --findings "$TESTDATA/findings_one.json" --out "$WORK/baseline.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"baseline_exists"* ]]
}

@test "kp-baseline classify: counts new finding with --now" {
  run "$KP_BASELINE" classify --baseline "$TESTDATA/baseline_valid.json" \
    --findings "$TESTDATA/findings_one.json" --now "2026-09-26T12:00:00Z"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"new": 1'* ]]
}

@test "kp-baseline freeze: writes new baseline in empty workdir" {
  local out="$WORK/new-baseline.json"
  run "$KP_BASELINE" freeze --findings "$TESTDATA/findings_one.json" --out "$out"
  [ "$status" -eq 0 ]
  [ -f "$out" ]
  run "$KP_BASELINE" validate "$out"
  [ "$status" -eq 0 ]
}
