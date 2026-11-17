#!/usr/bin/env bats

load test_helper

setup_repo() {
  local repo="$1"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" config user.email "kp-case-collision@test.invalid"
  git -C "$repo" config user.name "kp-case-collision"
}

@test "check-case-collisions fails on tracked paths that differ only by case" {
  local repo="${BATS_TEST_TMPDIR}/kp-case-collision-${BATS_TEST_NUMBER}"
  setup_repo "$repo"
  printf 'upper\n' >"$repo/A.md"
  printf 'lower\n' >"$repo/a.md"
  git -C "$repo" add A.md a.md

  kp_run "$KP_ROOT/scripts/check-case-collisions.sh" "$repo"

  [ "$status" -eq 1 ]
  [[ "$output" == *"A.md"* ]]
  [[ "$output" == *"a.md"* ]]
}

@test "check-case-collisions accepts unique paths with spaces and accents" {
  local repo="${BATS_TEST_TMPDIR}/kp-case-collision-${BATS_TEST_NUMBER}"
  setup_repo "$repo"
  printf 'one\n' >"$repo/space name.md"
  printf 'two\n' >"$repo/árvore.md"
  git -C "$repo" add "space name.md" "árvore.md"

  kp_run "$KP_ROOT/scripts/check-case-collisions.sh" "$repo"

  [ "$status" -eq 0 ]
  [[ "$output" == *"ok"* ]]
}
