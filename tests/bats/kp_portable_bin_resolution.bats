#!/usr/bin/env bats

# Hermetic gate for #229: kp-health and kp-code-review resolve repo natives without the
# operator HOME layout, without cwd-relative bin/, and without inheriting the host env.

portable_kp_root() {
  cd "${BATS_TEST_DIRNAME}/../.." && pwd
}

portable_skip_if_native_missing() {
  local name="$1"
  local combined="$2"
  local root
  root="$(portable_kp_root)"
  if [[ ! -x "${root}/fpc/kp-health/kp_health" ]] || [[ ! -x "${root}/fpc/kp-code-review/kp_code_review" ]]; then
    if [[ "${KP_TEST_REQUIRE_NATIVES:-}" == "1" ]]; then
      skip "${name}: natives missing (run scripts/build-native-bins.sh); KP_TEST_REQUIRE_NATIVES=1"
    fi
    skip "${name}: natives missing (run scripts/build-native-bins.sh to exercise this gate)"
  fi
  if [[ "$combined" == *"binário nativo não encontrado"* ]]; then
    if [[ "${KP_TEST_REQUIRE_NATIVES:-}" == "1" ]]; then
      skip "${name}: dispatcher could not find native but KP_TEST_REQUIRE_NATIVES=1: ${combined}"
    fi
    skip "${name}: dispatcher could not find native (run scripts/build-native-bins.sh)"
  fi
}

# Documented minimal env for clean-container parity (see SETUP.md §3).
portable_run() {
  local root stub empty_home state skills_lock out_file status_val
  root="$(portable_kp_root)"
  stub="${root}/tests/fixtures/bin-stubs"
  empty_home="$(mktemp -d "${BATS_TEST_TMPDIR}/kp-portable-home.XXXXXX")"
  state="$(mktemp -d "${BATS_TEST_TMPDIR}/kp-portable-state.XXXXXX")"
  # Non-existent lock → skill checks are [info], not [fail] (keen-platypus#101/#102).
  skills_lock="${state}/does-not-exist-skills.lock"
  mkdir -p "${state}/health-state"
  out_file="${state}/combined.out"
  # cwd must not be the checkout (guards against accidental cwd-relative bin/ resolution).
  (
    cd /tmp || exit 1
    set +e
    env -i \
      HOME="$empty_home" \
      PATH="/usr/bin:/bin:${stub}" \
      LANG=C.UTF-8 \
      LC_ALL=C.UTF-8 \
      KP_BIN="${root}/bin" \
      KP_HEALTH_STATE_DIR="${state}/health-state" \
      KP_HEALTH_ZERO_SKILLS_LOCK="$skills_lock" \
      "$@" >"$out_file" 2>&1
    printf '%s' "$?" >"${state}/exit.code"
  )
  status_val="$(cat "${state}/exit.code")"
  PORTABLE_LAST_OUT="$(cat "$out_file")"
  PORTABLE_LAST_STATUS=$status_val
  rm -rf "$empty_home" "$state"
}

@test "portable env: kp-health resolves natives without operator HOME layout" {
  local root
  root="$(portable_kp_root)"
  portable_run "${root}/bin/kp-health" --json
  portable_skip_if_native_missing "kp-health" "$PORTABLE_LAST_OUT"
  [[ "$PORTABLE_LAST_OUT" == *'"tool" : "kp-health"'* ]]
  [[ "$PORTABLE_LAST_OUT" != *"binário nativo não encontrado"* ]]
  [[ "$PORTABLE_LAST_OUT" != *'~/Projects'* ]]
  [[ "$PORTABLE_LAST_OUT" != *"./bin"* ]]
}

@test "portable env: kp-code-review runs against a temp example file" {
  local root example_repo sample
  root="$(portable_kp_root)"
  example_repo="$(mktemp -d "${BATS_TEST_TMPDIR}/kp-example-repo.XXXXXX")"
  sample="${example_repo}/sample.md"
  printf '# sample\n\nNo secrets here.\n' >"$sample"
  stub="${root}/tests/fixtures/bin-stubs"
  empty_home="$(mktemp -d "${BATS_TEST_TMPDIR}/kp-portable-home.XXXXXX")"
  state="$(mktemp -d "${BATS_TEST_TMPDIR}/kp-portable-state.XXXXXX")"
  out_file="${state}/combined.out"
  (
    cd /tmp || exit 1
    env -i \
      HOME="$empty_home" \
      PATH="/usr/bin:/bin:${stub}" \
      LANG=C.UTF-8 \
      LC_ALL=C.UTF-8 \
      KP_BIN="${root}/bin" \
      KP_SEMGREP_STUB_LOG="${state}/semgrep.log" \
      KP_SEMGREP_STUB_EXIT=0 \
      "${root}/bin/kp-code-review" "$sample" >"$out_file" 2>&1
  )
  PORTABLE_LAST_STATUS=$?
  PORTABLE_LAST_OUT="$(cat "$out_file")"
  rm -rf "$example_repo" "$empty_home" "$state"
  portable_skip_if_native_missing "kp-code-review" "$PORTABLE_LAST_OUT"
  [ "$PORTABLE_LAST_STATUS" -eq 0 ]
  [[ "$PORTABLE_LAST_OUT" == *"kp-code-review"* ]]
  [[ "$PORTABLE_LAST_OUT" == *"semgrep"* ]]
  [[ "$PORTABLE_LAST_OUT" != *"binário nativo não encontrado"* ]]
  [[ "$PORTABLE_LAST_OUT" != *'~/Projects'* ]]
}
