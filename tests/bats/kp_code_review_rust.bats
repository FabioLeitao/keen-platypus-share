#!/usr/bin/env bats

load test_helper

reset_stub_logs() {
  : >"$KP_CARGO_STUB_LOG"
  : >"$KP_SEMGREP_STUB_LOG"
}

@test "regression #187: crate .rs never invokes cargo clippy (build.rs RCE)" {
  export KP_CARGO_STUB_LOG="${BATS_TEST_TMPDIR}/cargo-stub.log"
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-stub.log"
  reset_stub_logs

  local rs_file="${KP_FIXTURE_ROOT}/rust-mini-crate/src/lib.rs"

  kp_run "$KP_BIN/kp-code-review" "$rs_file"

  [ "$status" -eq 0 ]
  [[ "$output" == *"cargo clippy não roda neste wrapper"* ]]
  [[ "$output" == *"keen-platypus#187"* ]]
  ! grep -q 'CLIPPY_MANIFEST:' "$KP_CARGO_STUB_LOG"
  ! grep -q 'CMD: cargo' "$KP_CARGO_STUB_LOG"
  grep -Fq -- '--config=p/rust' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/secrets' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--metrics=off' "$KP_SEMGREP_STUB_LOG"
}

@test "regression #88b: orphan .rs still scans with semgrep, no cargo" {
  export KP_CARGO_STUB_LOG="${BATS_TEST_TMPDIR}/cargo-stub-orphan.log"
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-stub-orphan.log"
  reset_stub_logs

  local orphan="${BATS_TEST_TMPDIR}/orphan.rs"
  printf 'fn main() {}\n' >"$orphan"

  kp_run "$KP_BIN/kp-code-review" "$orphan"

  [ "$status" -eq 0 ]
  [[ "$output" == *"cargo clippy não roda neste wrapper"* ]]
  ! grep -q 'CLIPPY_MANIFEST:' "$KP_CARGO_STUB_LOG"
  grep -Fq -- '--config=p/rust' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/secrets' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--metrics=off' "$KP_SEMGREP_STUB_LOG"
}

@test "regression #88c: semgrep uses p/rust ruleset for .rs targets" {
  export KP_CARGO_STUB_LOG="${BATS_TEST_TMPDIR}/cargo-stub-semgrep.log"
  export KP_SEMGREP_STUB_LOG="${BATS_TEST_TMPDIR}/semgrep-stub-semgrep.log"
  reset_stub_logs

  kp_run "$KP_BIN/kp-code-review" "${KP_FIXTURE_ROOT}/rust-mini-crate/src/lib.rs"

  [ "$status" -eq 0 ]
  [[ "$output" == *"semgrep p/rust + p/secrets (Rust)"* ]]
  [[ "$output" != *"semgrep --config auto (sempre, cobertura multi-linguagem)"* ]]
  grep -Fq 'CMD: semgrep' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/rust' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--config=p/secrets' "$KP_SEMGREP_STUB_LOG"
  grep -Fq -- '--metrics=off' "$KP_SEMGREP_STUB_LOG"
  ! grep -Fq -- '--config auto' "$KP_SEMGREP_STUB_LOG"
}
