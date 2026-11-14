#!/usr/bin/env bats

load test_helper

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-receipt-validate" && go build -o "${BATS_FILE_TMPDIR}/kp-receipt-validate" .)
}

setup() {
  RECEIPT_VALIDATE="${BATS_FILE_TMPDIR}/kp-receipt-validate"
  GOLDEN_DIR="$(cd "${BATS_TEST_DIRNAME}/../../go/kpreceipt/testdata" && pwd)"
}

@test "kp-receipt-validate: valid golden exits 0 with JSON summary" {
  run "$RECEIPT_VALIDATE" "$GOLDEN_DIR/receipt_clean.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"valid":true'* ]]
  [[ "$output" == *'"verdict":"clean"'* ]]
  [[ "$output" == *'"no_tool_failed":true'* ]]
  [[ "$output" == *'"has_findings":false'* ]]
  [[ "$output" == *'"active_findings":0'* ]]
  [[ "$output" == *'"total_findings":0'* ]]
}

@test "kp-receipt-validate: reads stdin when file is -" {
  run bash -c '"$1" - < "$2"' bash "$RECEIPT_VALIDATE" "$GOLDEN_DIR/receipt_clean.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"valid":true'* ]]
}

@test "kp-receipt-validate: no args exits 2" {
  run "$RECEIPT_VALIDATE"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
}

@test "kp-receipt-validate: newer_minor and unsupported_major exit 3" {
  run "$RECEIPT_VALIDATE" "$GOLDEN_DIR/invalid/newer_minor_version.json"
  [ "$status" -eq 3 ]
  [[ "$output" == *"newer_minor:"* ]]
  run "$RECEIPT_VALIDATE" "$GOLDEN_DIR/invalid/unsupported_major_version.json"
  [ "$status" -eq 3 ]
  [[ "$output" == *"unsupported_major:"* ]]
}

@test "kp-receipt-validate: invalid goldens exit 1 with stderr" {
  local cases=(
    "invalid/bad_sha.json:base_sha"
    "invalid/relative_tool_path.json:absolute"
    "invalid/finding_from_failed_tool.json:failed tools never yield findings"
    "invalid/unknown_field.json:unknown field"
    "invalid/path_with_dotdot.json:.."
  )
  local pair rel want
  for pair in "${cases[@]}"; do
    rel="${pair%%:*}"
    want="${pair#*:}"
    run "$RECEIPT_VALIDATE" "$GOLDEN_DIR/$rel"
    [ "$status" -eq 1 ]
    [[ "$output" == *"$want"* ]]
  done
}
