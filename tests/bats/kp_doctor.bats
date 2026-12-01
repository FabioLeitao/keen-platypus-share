#!/usr/bin/env bats

load test_helper

# Skill hash moved here from kp-health (keen-platypus#382). The other doctor rows
# must stay ok or info, or the "no lock" case cannot exit 0.

doctor_skill_env() {
  local dir filtered=""
  local _dirs
  IFS=':' read -ra _dirs <<< "$PATH"
  for dir in "${_dirs[@]}"; do
    [[ -z "$dir" ]] && continue
    # A host pipelock makes ProbePipelock a fail when `doctor --json --startup` is non-zero.
    if [[ -x "$dir/pipelock" ]]; then
      continue
    fi
    filtered+="${filtered:+:}$dir"
  done
  # Repo bin wins over tests/fixtures/bin-stubs (kp-code-review lives in both).
  PATH="${KP_BIN}:${filtered}"
  export PATH
  export KP_DOCTOR_ZERO_CONFIG="${BATS_TEST_TMPDIR}/kp-doctor-no-zero-config.json"
  unset KP_PIPELOCK_REQUIRED KP_ZERO_STUB_VERSION KP_ZERO_STUB_NO_SKILL_TOOL KP_ZERO_STUB_NO_ACP
  unset KP_HARNESS_CMD KP_HARNESS_EXEC_SUBCOMMAND
}

@test "kp-doctor skill check is info (not fail) when skills.lock does not exist at all" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-$$.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] skill code-review"* ]]
  [[ "$output" != *"[fail] skill"* ]]
}

@test "kp-doctor skill check is fail when skills.lock exists but the skill is missing from it" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-missing-entry.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  echo '{}' >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] skill code-review"* ]]
  [[ "$output" == *"não instalada"* ]]
}

@test "kp-doctor skill check is fail when the installed hash is stale vs. the repo" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-stale-hash.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  printf '{"code-review": {"source": "x", "hash": "sha256:0000000000000000000000000000000000000000000000000000000000000"}}' \
    >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] skill code-review"* ]]
  [[ "$output" == *"DESATUALIZADA"* ]]
}

@test "kp-doctor skill check is ok when the installed hash matches the repo" {
  local real_hash
  doctor_skill_env
  real_hash="sha256:$(sha256sum "${KP_ROOT}/skills/code-review/SKILL.md" | awk '{print $1}')"
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-matching-hash.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  printf '{"code-review": {"source": "x", "hash": "%s"}}' "$real_hash" \
    >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [[ "$output" == *"[ok] skill code-review"* ]]
}

@test "kp-doctor fails when the harness version lacks hdrtimeout or acpusage (#382)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.9.0
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-suffix-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-build"* ]]
  [[ "$output" == *"hdrtimeout"* ]]
  [[ "$output" == *"acpusage"* ]]
}

@test "kp-doctor accepts a harness suffix that carries hdrtimeout and acpusage (#382)" {
  doctor_skill_env
  unset KP_ZERO_STUB_VERSION
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-suffix-ok-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] harness-build"* ]]
  [[ "$output" == *"hdrtimeout"* ]]
  [[ "$output" == *"acpusage"* ]]
  [[ "$output" == *"[ok] harness-tools"* ]]
}

@test "kp-doctor fails when list-tools does not show skill (#393)" {
  doctor_skill_env
  export KP_ZERO_STUB_NO_SKILL_TOOL=1
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-tools-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-tools"* ]]
  [[ "$output" == *"tool skill ausente"* ]]
}

# Tarefa 5.7 (#467): harness-agnostic probes. The version rule exists only for known
# harnesses (zero >= 0.13.0, Twigpine/zero#1106 and #1137 in tag v0.10.0).

@test "kp-doctor accepts zero 0.13.0 without the legacy suffix (5.7)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION="0.13.0+up.9.ffd7bb21.databoar.0342e638.rmodel"
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57a-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] harness-build — zero 0.13.0"* ]]
  [[ "$output" == *"[ok] harness-acp"* ]]
}

@test "kp-doctor fails zero 0.9.0 with the version rule message (5.7)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.9.0
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57b-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-build — zero 0.9.0 < 0.13.0: abaixo da versão em que o KP foi validado"* ]]
}

@test "D5.10-2 kp-doctor warns about the recommended release on 0.13.0 and keeps exit 0 (#472)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.13.0
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-510a-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] harness-build — zero 0.13.0"* ]]
  [[ "$output" == *"[warn] harness-recommended"* ]]
  [[ "$output" == *"0.14.0"* ]]
}

@test "D5.10-3 kp-doctor omits harness-recommended on 0.14.0 and keeps exit 0 (#472)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.14.0
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-510b-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] harness-build — zero 0.14.0"* ]]
  [[ "$output" != *"harness-recommended"* ]]
}

@test "kp-doctor accepts the legacy suffix on a low version (5.7)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION="0.9.0+up.3.99721c76.databoar.db9559bb.hdrtimeout.scanignore.acpusage"
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57c-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] harness-build — zero 0.9.0"* ]]
}

@test "kp-doctor with KP_HARNESS_CMD=opencode is info on version and ok on ACP (5.7)" {
  local stub="${BATS_TEST_TMPDIR}/oc-bin"
  doctor_skill_env
  mkdir -p "$stub"
  cat >"${stub}/opencode" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "opencode v2.3.0" ;;
  acp) printf '%s\n' USAGE '  opencode acp [flags]' ;;
  *) printf '%s\n' USAGE '  opencode <subcommand> [flags] [<directory>]' ;;
esac
exit 0
STUB
  chmod +x "${stub}/opencode"
  PATH="${stub}:${PATH}"
  export KP_HARNESS_CMD=opencode
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57d-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] harness-build — opencode v2.3.0"* ]]
  [[ "$output" == *"tokens=n/d indica falta de usage"* ]]
  [[ "$output" == *"[ok] harness-acp"* ]]
  [[ "$output" != *"[fail] harness"* ]]
}

@test "kp-doctor fails when KP_HARNESS_CMD is not on PATH (5.7)" {
  doctor_skill_env
  export KP_HARNESS_CMD=kp-harness-inexistente-57
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57e-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-build — kp-harness-inexistente-57 ausente no PATH"* ]]
}

@test "kp-doctor fails when the harness does not speak ACP (5.7)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.13.0
  export KP_ZERO_STUB_NO_ACP=1
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-57f-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-acp"* ]]
}

# Tarefa 5.8 (#469): skills.lock is the zero's; with another harness it is info.
@test "D5.8-9 kp-doctor with KP_HARNESS_CMD=opencode does not judge the zero skills.lock (#469)" {
  local stub="${BATS_TEST_TMPDIR}/oc-bin"
  doctor_skill_env
  mkdir -p "$stub"
  cat >"${stub}/opencode" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  --version) echo "opencode v2.3.0" ;;
  acp) printf '%s\n' USAGE '  opencode acp [flags]' ;;
  *) printf '%s\n' USAGE '  opencode <subcommand> [flags] [<directory>]' ;;
esac
exit 0
STUB
  chmod +x "${stub}/opencode"
  PATH="${stub}:${PATH}"
  export KP_HARNESS_CMD=opencode
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-stale-58.lock"
  printf '{"code-review": {"source": "x", "hash": "sha256:00"}}' >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] skills — skills.lock é do zero"* ]]
  [[ "$output" != *"[fail] skill"* ]]
}
