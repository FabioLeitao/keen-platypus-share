#!/usr/bin/env bats

load test_helper

# Fails if any logged semgrep argv pairs registry "auto" with --metrics=off (#216).
assert_no_auto_with_metrics_off() {
  local log="$1"
  local line
  while IFS= read -r line; do
    [[ "$line" == *'--metrics=off'* ]] || continue
    if [[ "$line" == *'auto'* ]]; then
      echo "argv combines auto with --metrics=off: $line" >&2
      return 1
    fi
  done <"$log"
}

@test "regression #216: python target uses p/python+p/secrets, never auto with metrics off" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-py.log"
  export KP_SEMGREP_STUB_EXIT=0
  : >"$KP_SEMGREP_STUB_LOG"
  local py="${BATS_TEST_TMPDIR}/sample.py"
  printf 'def add(a, b):\n    return a + b\n' >"$py"

  kp_run "$KP_BIN/kp-code-review" "$py"

  [ "$status" -eq 0 ]
  [[ "$output" == *"semgrep p/python + p/secrets"* ]]
  [[ "$output" != *"semgrep --config auto"* ]]
  grep -Fq -- '--config=p/python' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/secrets' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--metrics=off' "$KP_SEMGREP_STUB_LOG"
  assert_no_auto_with_metrics_off "$KP_SEMGREP_STUB_LOG"
}

@test "regression #216: markdown target uses p/default+p/secrets, never auto with metrics off" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-md.log"
  export KP_SEMGREP_STUB_EXIT=0
  : >"$KP_SEMGREP_STUB_LOG"
  local md="${BATS_TEST_TMPDIR}/sample.md"
  printf '# sample\n\nA short note with no secrets.\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  [[ "$output" == *"semgrep p/default + p/secrets"* ]]
  [[ "$output" != *"semgrep --config auto"* ]]
  grep -Fq -- '--config=p/default' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/secrets' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--metrics=off' "$KP_SEMGREP_STUB_LOG"
  assert_no_auto_with_metrics_off "$KP_SEMGREP_STUB_LOG"
}

@test "regression #279: semgrep traceback with exit 1 is an execution failure, not a lint finding" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-tb.log"
  export KP_SEMGREP_STUB_TRACEBACK=1
  unset KP_SEMGREP_STUB_EXIT
  : >"$KP_SEMGREP_STUB_LOG"
  local md="${BATS_TEST_TMPDIR}/traceback.md"
  printf '# sample\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  [[ "$output" == *"erro de execução"* ]]
  [[ "$output" == *"semgrep: falhou"* ]]
  [[ "$output" != *"achado real de lint"* ]]
}

@test "regression #216: semgrep exit >= 2 is an execution failure, not a lint finding" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-fail.log"
  export KP_SEMGREP_STUB_EXIT=2
  : >"$KP_SEMGREP_STUB_LOG"
  local md="${BATS_TEST_TMPDIR}/broken.md"
  printf '# sample\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  [[ "$output" == *"erro de execução"* ]]
  [[ "$output" == *"semgrep: falhou"* ]]
  [[ "$output" != *"achado real de lint"* ]]
}

@test "regression #279: semgrep gets a private writable state dir when unset (#279)" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-priv.log"
  export KP_SEMGREP_STUB_REQUIRE_SETTINGS=1
  unset KP_SEMGREP_STUB_TRACEBACK KP_SEMGREP_STUB_EXIT SEMGREP_SETTINGS_FILE SEMGREP_LOG_FILE
  : >"$KP_SEMGREP_STUB_LOG"
  local md="${BATS_TEST_TMPDIR}/priv-state.md"
  printf '# sample\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  local settings parent
  settings="$(grep '^ENV:SEMGREP_SETTINGS_FILE=' "$KP_SEMGREP_STUB_LOG" | head -1 | cut -d= -f2-)"
  [[ -n "$settings" ]]
  [[ "$settings" == *"/kp-semgrep-"* ]]
  grep -Fq 'ENV:SEMGREP_SETTINGS_DIR_MODE=700' "$KP_SEMGREP_STUB_LOG"
  parent="$(dirname "$settings")"
  [[ ! -d "$parent" ]]
}

@test "regression #279: semgrep version check disabled when unset (#279)" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-verchk.log"
  export KP_SEMGREP_STUB_EXIT=0
  unset KP_SEMGREP_STUB_REQUIRE_SETTINGS KP_SEMGREP_STUB_TRACEBACK SEMGREP_ENABLE_VERSION_CHECK
  : >"$KP_SEMGREP_STUB_LOG"
  local md="${BATS_TEST_TMPDIR}/verchk-default.md"
  printf '# sample\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  grep -Fq 'ENV:SEMGREP_ENABLE_VERSION_CHECK=0' "$KP_SEMGREP_STUB_LOG"
}

@test "regression #279: caller-set SEMGREP_ENABLE_VERSION_CHECK is not replaced (#279)" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-verchk-caller.log"
  export KP_SEMGREP_STUB_EXIT=0
  unset KP_SEMGREP_STUB_REQUIRE_SETTINGS KP_SEMGREP_STUB_TRACEBACK
  local md="${BATS_TEST_TMPDIR}/verchk-caller.md"
  printf '# sample\n' >"$md"

  SEMGREP_ENABLE_VERSION_CHECK=1 kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  grep -Fq 'ENV:SEMGREP_ENABLE_VERSION_CHECK=1' "$KP_SEMGREP_STUB_LOG"
}

@test "regression #279: caller-set SEMGREP_SETTINGS_FILE is not replaced (#279)" {
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-caller.log"
  export KP_SEMGREP_STUB_REQUIRE_SETTINGS=1
  unset KP_SEMGREP_STUB_TRACEBACK KP_SEMGREP_STUB_EXIT SEMGREP_LOG_FILE
  local md="${BATS_TEST_TMPDIR}/caller.md" settings="${BATS_TEST_TMPDIR}/operator-semgrep-settings.yml"
  printf '# sample\n' >"$md"
  : >"$settings"
  SEMGREP_SETTINGS_FILE="$settings" kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  grep -Fq "ENV:SEMGREP_SETTINGS_FILE=$settings" "$KP_SEMGREP_STUB_LOG"
  [[ "$settings" != *"/kp-semgrep-"* ]]
}

@test "regression #216: semgrep exit 1 with [ERROR] mid-line stays a lint finding" {
  local stubdir="${BATS_TEST_TMPDIR}/semgrep-midline-bin"
  mkdir -p "$stubdir"
  cat >"$stubdir/semgrep" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '  12│ log("[ERROR] disk full")'
exit 1
EOF
  chmod +x "$stubdir/semgrep"
  export PATH="${stubdir}:${PATH}"
  local md="${BATS_TEST_TMPDIR}/midline.md"
  printf '# sample\n' >"$md"

  kp_run "$KP_BIN/kp-code-review" "$md"

  [ "$status" -eq 0 ]
  [[ "$output" != *"erro de execução"* ]]
  [[ "$output" == *"achado real de lint"* ]]
}

@test "opt-in #279: real semgrep survives read-only HOME (KP_SEMGREP_REAL=1)" {
  if [[ "${KP_SEMGREP_REAL:-}" != "1" ]]; then
    skip "set KP_SEMGREP_REAL=1 to run against a real semgrep on PATH"
  fi
  local real_path real_semgrep seg
  real_path="${KP_BIN}"
  for seg in $(echo "$PATH" | tr ':' ' '); do
    [[ "$seg" == "$KP_STUB_PATH" ]] && continue
    real_path="${real_path}:${seg}"
  done
  real_semgrep="$(PATH="$real_path" command -v semgrep || true)"
  [[ -n "$real_semgrep" ]] || skip "no semgrep on PATH outside bin-stubs"
  [[ "$real_semgrep" != "${KP_STUB_PATH}/semgrep" ]] || skip "only the hermetic semgrep stub is on PATH"

  local ro_home py
  ro_home="${BATS_TEST_TMPDIR}/kp-semgrep-ro-home"
  mkdir -p "$ro_home"
  chmod 555 "$ro_home"
  py="${BATS_TEST_TMPDIR}/kp-semgrep-ro-sample.py"
  printf 'def bad():\n    password = "AKIAIOSFODNN7EXAMPLE"\n' >"$py"

  unset KP_SEMGREP_STUB_LOG KP_SEMGREP_STUB_EXIT KP_SEMGREP_STUB_TRACEBACK KP_SEMGREP_STUB_REQUIRE_SETTINGS
  unset SEMGREP_SETTINGS_FILE SEMGREP_LOG_FILE SEMGREP_ENABLE_VERSION_CHECK

  HOME="$ro_home" PATH="$real_path" kp_run "$KP_BIN/kp-code-review" "$py"

  chmod 755 "$ro_home" 2>/dev/null || true

  [ "$status" -eq 0 ]
  [[ "$output" == *"semgrep p/python + p/secrets"* ]]
  [[ "$output" != *"erro de execução"* ]]
  [[ "$output" != *"Traceback (most recent call last):"* ]]
  [[ "$output" != *"semgrep: falhou"* ]]
}
