#!/usr/bin/env bats

load test_helper

SAMPLE_FINDING='{"finding_id":"KP-001","target":"lab.example.com","level":"error","message":"OpenSSH desatualizado","cve_id":"CVE-2024-6387","evidence_verbatim":"22/tcp open ssh"}'

sage_triage_env_clear() {
  unset KP_SAGE_ENDPOINT KP_SAGE_LICENSE_JWT_FILE KP_SAGE_BIN KP_SAGE_TIMEOUT KP_SAGE_TRAP_LOG
  unset KP_LICENSE_CHECK_BIN KP_LICENSE_ED25519_PUB KP_LICENSE_MLDSA_PUB KP_SAGE_REMORA_DIR KP_SAGE_PERSONA
  unset SAGE_LICENSE_JWT_FILE SAGE_LICENSE_ED25519_PUB SAGE_LICENSE_MLDSA_PUB
  unset EXPECT_SAGE_LICENSE_JWT_FILE EXPECT_SAGE_LICENSE_ED25519_PUB
  # "No config" must hold regardless of what a real machine happens to have
  # on disk -- CanonicalLicensePath's fallback (added 2026-09-18) checks
  # XDG_CONFIG_HOME/databoar/license.jwt, and the "sem env vars" test broke
  # for real the moment license-studio's `studio sign -deploy auto` put a
  # real file there on this exact machine. Point XDG_CONFIG_HOME at a
  # directory that provably has nothing in it by default; tests that
  # specifically exercise the fallback (below) override this themselves.
  export XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/kp-test-no-xdg-config-default"
}

sage_triage_run() {
  run --separate-stderr bash -c '"$@"' bash "$KP_BIN/kp-sage-triage" <<<"$SAMPLE_FINDING"
}

@test "kp-sage-triage: sem env vars usa embarcado sem invocar Sage" {
  sage_triage_env_clear
  export KP_SAGE_TRAP_LOG="${BATS_TEST_TMPDIR}/sage-trap.log"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-trap"
  : >"$KP_SAGE_TRAP_LOG"

  sage_triage_run
  [ "$status" -eq 0 ]
  [ ! -f "$KP_SAGE_TRAP_LOG" ] || [ ! -s "$KP_SAGE_TRAP_LOG" ]

  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.triage_label | contains("Sage não configurado")' >/dev/null
  echo "$output" | jq -e '.recommend_deep_test == true' >/dev/null
  echo "$output" | jq -e '.sage_response == null' >/dev/null
}

@test "kp-sage-triage: Sage configurado mas indisponível faz fallback embarcado" {
  sage_triage_env_clear
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test.lic"
  printf 'eyJ.test.license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-fail"
  export KP_SAGE_TIMEOUT=3

  sage_triage_run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.triage_label | contains("Sage indisponível")' >/dev/null
  echo "$output" | jq -e '.sage_response == null' >/dev/null
}

@test "kp-sage-triage: sem KP_SAGE_LICENSE_JWT_FILE, mas com license.jwt no path canônico, ainda consulta Sage" {
  sage_triage_env_clear
  export XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/xdgcfg"
  mkdir -p "${XDG_CONFIG_HOME}/databoar"
  printf 'eyJ.test.license' >"${XDG_CONFIG_HOME}/databoar/license.jwt"
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-fail"
  export KP_SAGE_TIMEOUT=3

  sage_triage_run
  [ "$status" -eq 0 ]
  # Reaching "Sage indisponível" (not "Sage não configurado") proves KP
  # actually attempted the call -- i.e. it found the license via the
  # canonical-path fallback (CanonicalLicensePath), not the explicit env var.
  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.triage_label | contains("Sage indisponível")' >/dev/null
}

@test "kp-sage-triage: KP_SAGE_LICENSE_JWT_FILE explícito vence o path canônico" {
  sage_triage_env_clear
  export XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/xdgcfg2"
  mkdir -p "${XDG_CONFIG_HOME}/databoar"
  printf 'eyJ.canonical.license' >"${XDG_CONFIG_HOME}/databoar/license.jwt"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/explicit-nonexistent.lic"
  export KP_SAGE_TRAP_LOG="${BATS_TEST_TMPDIR}/sage-trap-explicit.log"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-trap"
  : >"$KP_SAGE_TRAP_LOG"

  sage_triage_run
  [ "$status" -eq 0 ]
  # The explicit var points at a file that doesn't exist -- must fail closed
  # (TrySage never reaches the Sage subprocess at all), never silently
  # substitute the canonical path just because the explicit one is broken.
  [ ! -s "$KP_SAGE_TRAP_LOG" ]
  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.sage_response == null' >/dev/null
}

@test "kp-sage-triage: license invalida no pre-flight nunca chega a chamar Sage" {
  sage_triage_env_clear
  export KP_SAGE_TRAP_LOG="${BATS_TEST_TMPDIR}/sage-trap.log"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-invalid.lic"
  printf 'not-a-valid-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-trap"
  : >"$KP_SAGE_TRAP_LOG"

  sage_triage_run
  [ "$status" -eq 0 ]
  [ ! -s "$KP_SAGE_TRAP_LOG" ]
  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.sage_response == null' >/dev/null
}

@test "kp-sage-triage: Sage mock com sucesso rotula sage-real" {
  sage_triage_env_clear
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-success"
  export KP_SAGE_TIMEOUT=3

  sage_triage_run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.triage_source == "sage-real"' >/dev/null
  echo "$output" | jq -e '.triage_label | contains("triagem Sage")' >/dev/null
  echo "$output" | jq -e '.recommend_deep_test == true' >/dev/null
  echo "$output" | jq -e '.sage_response.decisions[0].reason | contains("Sage stub")' >/dev/null
}

# sage-remora verify-license! (after PR #74) refuses with
# "LICENSE: untrusted_key_override" and exit 4 when SAGE_LICENSE_ED25519_PUB
# or SAGE_LICENSE_MLDSA_PUB is set. Live on Remora: SAGE_LICENSE_ED25519_PUB=/tmp/fake.pem
# exits 4 untrusted_key_override; only SAGE_LICENSE_JWT_FILE with a fake token
# gets past that check and fails later with "license invalid: malformed token".
# docs/USAGE.md in sage-remora says "Do not set" those public-key variables.

@test "kp-sage-triage: does not bridge license public keys (sage-remora untrusted_key_override)" {
  sage_triage_env_clear
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  printf 'dummy-org-pubkey-content' >"$KP_LICENSE_ED25519_PUB"
  export KP_LICENSE_MLDSA_PUB="${BATS_TEST_TMPDIR}/dummy-mldsa.pub"
  printf 'dummy-mldsa-pubkey-content' >"$KP_LICENSE_MLDSA_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-env-check"
  export KP_SAGE_TIMEOUT=3
  export EXPECT_SAGE_LICENSE_JWT_FILE="$KP_SAGE_LICENSE_JWT_FILE"

  sage_triage_run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.triage_source == "sage-real"' >/dev/null
  echo "$output" | jq -e '.sage_response.decisions[0].reason | contains("env bridge verified")' >/dev/null
}

@test "kp-sage-triage: a preset SAGE_LICENSE_ED25519_PUB is left untouched (sage-remora untrusted_key_override)" {
  sage_triage_env_clear
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  printf 'dummy-org-pubkey-content' >"$KP_LICENSE_ED25519_PUB"
  export KP_LICENSE_MLDSA_PUB="${BATS_TEST_TMPDIR}/dummy-mldsa.pub"
  printf 'dummy-mldsa-pubkey-content' >"$KP_LICENSE_MLDSA_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-env-check"
  export KP_SAGE_TIMEOUT=3
  export SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/operator-chosen.lic"
  printf 'operator-chosen-license' >"$SAGE_LICENSE_JWT_FILE"
  export SAGE_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/operator-chosen-ed25519.pub"
  printf 'operator-chosen-pubkey' >"$SAGE_LICENSE_ED25519_PUB"
  export EXPECT_SAGE_LICENSE_JWT_FILE="$SAGE_LICENSE_JWT_FILE"
  export EXPECT_SAGE_LICENSE_ED25519_PUB="$SAGE_LICENSE_ED25519_PUB"

  sage_triage_run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.triage_source == "sage-real"' >/dev/null
}

@test "kp-sage-triage: timeout Sage faz fallback embarcado silencioso" {
  sage_triage_env_clear
  export KP_SAGE_ENDPOINT="https://sage.example.invalid/v1/triage"
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN="${KP_STUB_PATH}/sage-timeout"
  export KP_SAGE_TIMEOUT=1
  export KP_TEST_STUB_SLEEP=5

  sage_triage_run
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.triage_source == "embedded"' >/dev/null
  echo "$output" | jq -e '.triage_label | contains("Sage indisponível")' >/dev/null
}
