#!/usr/bin/env bats
# 5.45 (#533), revisão da PR #537, bloqueante 3: a config do gitleaks do repo não libera um segredo
# generic-api-key só por estar no arquivo dos testes de lacuna do kp-redact, nem um sk-live-ABCD… em outro
# arquivo. Os valores sintéticos são montados em tempo de execução, para este arquivo não acender o scan.
# Roda o gitleaks fixado (scripts/.cache/gitleaks, 8.30.1) com `dir` numa pasta temporária do bats.

load test_helper

gl_bin() {
  printf '%s' "${KP_CODE_REVIEW_GITLEAKS_BIN:-${KP_ROOT}/scripts/.cache/gitleaks}"
}

# exit 2 = leak found (--exit-code 2); 0 = clean; 1 = config error, never a detection
gl_scan() {
  local rc=0
  "$(gl_bin)" dir --no-banner --redact --exit-code 2 --config "${KP_ROOT}/.gitleaks.toml" "$1" >/dev/null 2>&1 ||
    rc=$?
  printf '%s' "$rc"
}

gl_tok() {
  local a="Qx7vR2mK9pLz4T" b="nB8wYc3HjD6sFg"
  printf '%s' "${a}${b}" | head -c "$1"
}

setup_file() {
  local b
  b="${KP_CODE_REVIEW_GITLEAKS_BIN:-$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)/scripts/.cache/gitleaks}"
  [[ -x "$b" ]] || skip "gitleaks fixado ausente em scripts/.cache"
}

@test "5.45 gitleaks: control, a generic api key in another file is caught" {
  local d="${BATS_TEST_TMPDIR}/ctrl"
  mkdir -p "$d/other"
  printf '"api_key": "%s"\n' "$(gl_tok 28)" >"$d/other/ctrl.go"
  [ "$(gl_scan "$d")" -eq 2 ]
}

@test "5.45 gitleaks: another token in the kp-redact gap test file is caught (no path-only allowlist)" {
  local d="${BATS_TEST_TMPDIR}/samefile"
  mkdir -p "$d/go/kp-redact"
  printf '"api_key": "%s"\n' "$(gl_tok 28)" >"$d/go/kp-redact/redact_gaps_test.go"
  [ "$(gl_scan "$d")" -eq 2 ]
}

@test "5.45 gitleaks: an sk-live-ABCD value in another file is caught (no regex-only allowlist)" {
  local d="${BATS_TEST_TMPDIR}/prefix"
  mkdir -p "$d/other"
  printf '"api_key": "%s%s"\n' "sk-live-" "ABCD1234$(gl_tok 20)" >"$d/other/real.go"
  [ "$(gl_scan "$d")" -eq 2 ]
}

@test "5.45 gitleaks: the committed kp-redact gap test file scans clean" {
  local d="${BATS_TEST_TMPDIR}/real"
  mkdir -p "$d/go/kp-redact"
  cp "${KP_ROOT}/go/kp-redact/redact_gaps_test.go" "$d/go/kp-redact/"
  [ "$(gl_scan "$d")" -eq 0 ]
}

@test "5.45 gitleaks: the exact synthetic sk-live value in another file is caught (path AND value)" {
  local d="${BATS_TEST_TMPDIR}/exact"
  mkdir -p "$d/other"
  printf '+echo "x"; API_KEY=%s%s\n' "sk-live-" "ABCD1234" >"$d/other/real.go"
  [ "$(gl_scan "$d")" -eq 2 ]
}
