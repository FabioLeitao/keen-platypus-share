#!/usr/bin/env bats
# A git hook exports GIT_DIR, GIT_INDEX_FILE and friends to whatever it runs, and those variables override
# `git -C <dir>`. Tests that run git in a temporary directory then hit the REAL repository: the pre-push hook of
# this repo once left six "init" commits on the epic branch and wrote core.bare and user.name into the shared
# config. These tests keep every layer that can stop it in place.

load test_helper

@test "the bats setup drops every GIT_* variable, so a test never inherits a hook's environment" {
  run env GIT_DIR=/nonexistent GIT_INDEX_FILE=/nonexistent GIT_WORK_TREE=/nonexistent GIT_PREFIX=x \
    bash -c 'BATS_TEST_DIRNAME="$1"; BATS_TEST_TMPDIR="$2"; source "$1/test_helper.bash"; setup; env | grep -c "^GIT_" || true' _ "$BATS_TEST_DIRNAME" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "0" ]
}

@test "the pre-push hook unsets GIT_* before it runs the gate" {
  cd "$KP_ROOT"
  grep -q 'unset "\$_v"' .githooks/pre-push
  # and the unset comes before the gate is started
  local u g
  u="$(grep -n 'unset "\$_v"' .githooks/pre-push | head -1 | cut -d: -f1)"
  g="$(grep -n 'check-all.sh' .githooks/pre-push | tail -1 | cut -d: -f1)"
  [ "$u" -lt "$g" ]
}

@test "every Go test package that runs git has a TestMain that drops GIT_* variables" {
  cd "$KP_ROOT"
  local d bad=""
  for d in go/*/ tui/; do
    if ls "$d"*_test.go >/dev/null 2>&1 && grep -lq 'exec.Command("git"' "$d"*_test.go 2>/dev/null; then
      grep -lq 'HasPrefix(name, "GIT_")' "$d"*_test.go 2>/dev/null || bad="$bad $d"
    fi
  done
  [ -z "$bad" ] || { echo "runs git in tests but never drops GIT_*:$bad" >&2; return 1; }
}
