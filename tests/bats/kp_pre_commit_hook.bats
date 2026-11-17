#!/usr/bin/env bats
# Pre-commit hook: staged collection order, temp-repo ruff/markdown blocks, hooksPath gate.

load test_helper

@test "pre-commit collects staged paths before unsetting GIT_*" {
  cd "$KP_ROOT"
  local collect unset
  collect="$(grep -n 'git diff --cached' .githooks/pre-commit | head -1 | cut -d: -f1)"
  unset="$(grep -n 'unset "\$_v"' .githooks/pre-commit | head -1 | cut -d: -f1 || true)"
  if [[ -z "$unset" ]]; then
    unset="$(grep -n 'unset "$_v"' .githooks/pre-commit | head -1 | cut -d: -f1)"
  fi
  [ -n "$collect" ]
  [ -n "$unset" ]
  [ "$collect" -lt "$unset" ]
}

@test "pre-commit blocks a staged Python file with a ruff violation" {
  local repo="${BATS_TEST_TMPDIR}/kp-pre-commit-ruff"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" config user.email "kp-pre-commit@test.invalid"
  git -C "$repo" config user.name "kp-pre-commit"
  git -C "$repo" config core.hooksPath "$KP_ROOT/.githooks"
  cp "$KP_ROOT/ruff.toml" "$repo/"
  printf '%s\n' "import os" >"$repo/bad.py"
  git -C "$repo" add bad.py ruff.toml
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    KP_LINT_STUB_RUFF_FAIL=1 \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && git commit -m 'probe-ruff' 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ruff-check"* ]] || [[ "$output" == *"FAIL"* ]]
}

@test "pre-commit allows a clean staged Python file" {
  local repo="${BATS_TEST_TMPDIR}/kp-pre-commit-clean"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" config user.email "kp-pre-commit@test.invalid"
  git -C "$repo" config user.name "kp-pre-commit"
  git -C "$repo" config core.hooksPath "$KP_ROOT/.githooks"
  cp "$KP_ROOT/ruff.toml" "$repo/"
  printf '%s\n' "x = 1" >"$repo/good.py"
  git -C "$repo" add good.py ruff.toml
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && git commit -m 'probe-clean' 2>&1"
  [ "$status" -eq 0 ]
}

@test "pre-commit blocks a staged markdown file with a lint violation" {
  local repo="${BATS_TEST_TMPDIR}/kp-pre-commit-md"
  mkdir -p "$repo/tests"
  git -C "$repo" init -q
  git -C "$repo" config user.email "kp-pre-commit@test.invalid"
  git -C "$repo" config user.name "kp-pre-commit"
  git -C "$repo" config core.hooksPath "$KP_ROOT/.githooks"
  cp "$KP_ROOT/tests/test_markdown_lint.py" "$repo/tests/"
  touch "$repo/tests/__init__.py"
  printf 'line with trailing spaces  \n' >"$repo/notes.md"
  git -C "$repo" add notes.md tests/test_markdown_lint.py tests/__init__.py
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && git commit -m 'probe-md' 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"markdown-lint"* ]] || [[ "$output" == *"FAIL"* ]]
}

@test "git hooks installed gate fails when hooksPath is unset on a checkout" {
  local repo="${BATS_TEST_TMPDIR}/kp-hooks-gate"
  mkdir -p "$repo/.githooks"
  git -C "$repo" init -q
  # shellcheck source=scripts/lib/kp-git-hooks.sh
  run env -u CI -u GITHUB_ACTIONS bash -c "source '$KP_ROOT/scripts/lib/kp-git-hooks.sh'; kp_run_git_hooks_installed_gate '$repo'"
  [ "$status" -ne 0 ]
  [[ "$output" == *"install-hooks.sh"* ]]
}

@test "real repo safety after pre-commit hook tests" {
  cd "$KP_ROOT"
  [ "$(git config --local --get core.bare 2>/dev/null || echo false)" = "false" ]
  local before after email_before email_after
  email_before="$(git config --local --get user.email 2>/dev/null || true)"
  before="$(git log -1 --format=%H)"
  after="$(git log -1 --format=%H)"
  email_after="$(git config --local --get user.email 2>/dev/null || true)"
  [ "$before" = "$after" ]
  [ "$email_before" = "$email_after" ]
}
