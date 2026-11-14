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
  export KP_DOCTOR_ZERO_CONFIG="${BATS_TMPDIR}/kp-doctor-no-zero-config.json"
  unset KP_PIPELOCK_REQUIRED KP_ZERO_STUB_VERSION KP_ZERO_STUB_NO_SKILL_TOOL
}

@test "kp-doctor skill check is info (not fail) when skills.lock does not exist at all" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/does-not-exist-$$.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] skill code-review"* ]]
  [[ "$output" != *"[fail] skill"* ]]
}

@test "kp-doctor skill check is fail when skills.lock exists but the skill is missing from it" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/skills-missing-entry.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  echo '{}' >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] skill code-review"* ]]
  [[ "$output" == *"não instalada"* ]]
}

@test "kp-doctor skill check is fail when the installed hash is stale vs. the repo" {
  doctor_skill_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/skills-stale-hash.lock"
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
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/skills-matching-hash.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  printf '{"code-review": {"source": "x", "hash": "%s"}}' "$real_hash" \
    >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  kp_run "$KP_BIN/kp-doctor"
  [[ "$output" == *"[ok] skill code-review"* ]]
}

@test "kp-doctor fails when the harness version lacks hdrtimeout or acpusage (#382)" {
  doctor_skill_env
  export KP_ZERO_STUB_VERSION=0.9.0
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/does-not-exist-suffix-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-build"* ]]
  [[ "$output" == *"hdrtimeout"* ]]
  [[ "$output" == *"acpusage"* ]]
}

@test "kp-doctor accepts a harness suffix that carries hdrtimeout and acpusage (#382)" {
  doctor_skill_env
  unset KP_ZERO_STUB_VERSION
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/does-not-exist-suffix-ok-$$.lock"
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
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TMPDIR}/does-not-exist-tools-$$.lock"
  kp_run "$KP_BIN/kp-doctor"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-tools"* ]]
  [[ "$output" == *"tool skill ausente"* ]]
}
