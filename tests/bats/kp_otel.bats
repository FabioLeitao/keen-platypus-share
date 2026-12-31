#!/usr/bin/env bats

load test_helper

setup() {
  kp_bats_common_setup
  export KP_OTEL_SAVED_HARNESS_CMD="${KP_HARNESS_CMD:-}"
  unset KP_HARNESS_CMD
}

teardown() {
  if [[ -n "${KP_OTEL_SAVED_HARNESS_CMD:-}" ]]; then
    export KP_HARNESS_CMD="$KP_OTEL_SAVED_HARNESS_CMD"
  else
    unset KP_HARNESS_CMD
  fi
}

@test "#180: kp-otel without endpoint is exit 3" {
  run bash -c 'env -u OTEL_EXPORTER_OTLP_ENDPOINT -u KP_OTEL_ENDPOINT "$1" -- true 2>&1' \
    bash "$KP_BIN/kp-otel"
  [ "$status" -eq 3 ]
  [[ "$output" == *"não configurado"* ]]
}

@test "#180: kp-otel rejects non-http(s) endpoint" {
  run bash -c 'env OTEL_EXPORTER_OTLP_ENDPOINT=ftp://collector.example "$1" -- true 2>&1' \
    bash "$KP_BIN/kp-otel"
  [ "$status" -eq 3 ]
  [[ "$output" == *"http(s)"* ]]
}

@test "#180: kp-otel --help" {
  run "$KP_BIN/kp-otel" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"kp-otel"* ]]
}

@test "dispatch otel wrap: export confirmation never pollutes wrapped stdout" {
  # kp-health --json must stay one JSON document on stdout; span export belongs on stderr only.
  kp_bats_skills_lock_sync
  kp_run_stdout "$KP_BIN/kp-health" --json
  [ "$status" -eq 0 ]
  [[ "$output" != *"kp-otel:"* ]]
  [[ "$stderr" == *"kp-otel:"* ]]
  printf '%s' "$output" | python3 -c 'import json,sys; json.load(sys.stdin)'
}
