#!/usr/bin/env bats

load test_helper

deep_test_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-deep-test-home"
  rm -rf "$HOME"
  mkdir -p "$HOME"
  export KP_DEEP_TEST_STRIX_BIN="${KP_STUB_PATH}/strix"
  export KP_DEEP_TEST_FIXTURE_DIR="$1"
}

kp_run_merged() {
  run bash -c '"$@" 2>&1' bash "$@"
}

@test "kp-deep-test: falta de flags obrigatórias rejeita com erro claro" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  kp_run_merged "$KP_BIN/kp-deep-test"
  [ "$status" -eq 2 ]
  [[ "$output" == *"--target é obrigatório"* ]]

  kp_run_merged "$KP_BIN/kp-deep-test" --target lab.example.com
  [ "$status" -eq 2 ]
  [[ "$output" == *"--scope é obrigatório"* ]]

  kp_run_merged "$KP_BIN/kp-deep-test" --target lab.example.com --scope diff
  [ "$status" -eq 2 ]
  [[ "$output" == *"--budget-usd é obrigatório"* ]]

  kp_run_merged "$KP_BIN/kp-deep-test" --target lab.example.com --scope diff --budget-usd 5
  [ "$status" -eq 2 ]
  [[ "$output" == *"--max-turns é obrigatório"* ]]

  kp_run_merged "$KP_BIN/kp-deep-test" --target lab.example.com --scope auto --budget-usd 5 --max-turns 3
  [ "$status" -eq 2 ]
  [[ "$output" == *"--scope deve ser diff ou full"* ]]
}

@test "kp-deep-test: fixture completed produz SARIF normalizado" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target lab.example.com \
    --scope diff \
    --budget-usd 5 \
    --max-turns 10 \
    --instruction "hermetic fixture"
  [ "$status" -eq 0 ]
  [[ "$output" == *"run status=completed"* ]]
  [[ "$output" == *"kp-notify-webhook"* ]]

  sarif="$(printf '%s\n' "$output" | sed -n '/^{/,/^}$/p')"
  echo "$sarif" | jq -e '.version == "2.1.0"' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[0].ruleId == "KP-DEEP-TEST-001"' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[0].level == "error"' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[0].message.text | contains("Hermetic fixture")' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[0].locations[0].physicalLocation.artifactLocation.uri == "https://lab.example.com/login"' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[1].ruleId == "KP-DEEP-TEST-002"' >/dev/null
  echo "$sarif" | jq -e '.runs[0].results[1] | has("locations") | not' >/dev/null
}

@test "kp-deep-test: status stopped nunca reporta cobertura completa" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/stopped"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target lab.example.com \
    --scope full \
    --budget-usd 1 \
    --max-turns 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"run status=stopped"* ]]
  [[ "$output" == *"NÃO é cobertura completa"* ]]
  ! [[ "$output" == *"run status=completed"* ]]
}

@test "kp-deep-test: host permanece black-box (-n)" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target lab.example.com \
    --scope diff \
    --budget-usd 5 \
    --max-turns 10
  [ "$status" -eq 0 ]
  [[ "$output" == *"modo black-box (-n)"* ]]
  [[ "$(head -n 1 "${HOME}/strix-stub-argv.txt")" == "-n" ]]
}

@test "kp-deep-test: URL com path permanece black-box (-n)" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target https://lab.example.com/login \
    --scope diff \
    --budget-usd 5 \
    --max-turns 10
  [ "$status" -eq 0 ]
  [[ "$(head -n 1 "${HOME}/strix-stub-argv.txt")" == "-n" ]]
}

@test "kp-deep-test: path local existente usa white-box (-t)" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  mkdir -p "${HOME}/local-src"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target "${HOME}/local-src" \
    --scope diff \
    --budget-usd 5 \
    --max-turns 10
  [ "$status" -eq 0 ]
  [[ "$output" == *"modo white-box (-t)"* ]]
  [[ "$(head -n 1 "${HOME}/strix-stub-argv.txt")" == "-t" ]]
}

@test "kp-deep-test: path inexistente não é tratado como host" {
  deep_test_env "${KP_FIXTURE_ROOT}/deep-test/completed"
  kp_run_merged "$KP_BIN/kp-deep-test" \
    --target /no/such/kp-185-missing \
    --scope diff \
    --budget-usd 5 \
    --max-turns 10
  [ "$status" -eq 2 ]
  [[ "$output" == *"não tratado como host"* ]]
  [ ! -f "${HOME}/strix-stub-argv.txt" ]
}
