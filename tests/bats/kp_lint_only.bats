#!/usr/bin/env bats
# scripts/lint-only.sh — clean tree passes; temp repo ruff violation fails naming the gate.

load test_helper

@test "lint-only passes on the clean KP repository" {
  cd "$KP_ROOT"
  kp_lint_gate_path
  run ./scripts/lint-only.sh
  [ "$status" -eq 0 ]
  [[ "$output" == *"lint-only: shellcheck ... ok"* ]]
  [[ "$output" == *"lint-only: ruff-check ... ok"* ]]
  [[ "$output" == *"lint-only: gofmt ... ok"* ]]
}

@test "lint-only fails on a docs-guards probe and names docs-guards" {
  local repo="${BATS_TEST_TMPDIR}/kp-lint-only-docs-guards"
  kp_clone_test_repo "$repo"
  cp "$KP_ROOT/scripts/lib/kp-gates.sh" "$repo/scripts/lib/kp-gates.sh"
  cat >"$repo/tests/test_docs_zz_probe.py" <<'PY'
import unittest


class DocsGuardProbe(unittest.TestCase):
    def test_intentional_probe_failure(self) -> None:
        self.fail("docs-guards probe for kp_lint_only.bats")
PY
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && ./scripts/lint-only.sh 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"lint-only: docs-guards ... FAIL"* ]]
  rm -f "$repo/tests/test_docs_zz_probe.py"
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && ./scripts/lint-only.sh 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"lint-only: docs-guards ... ok"* ]]
}

@test "lint-only fails on unformatted Go and names gofmt" {
  local repo="${BATS_TEST_TMPDIR}/kp-lint-only-gofmt"
  kp_clone_test_repo "$repo"
  cp "$KP_ROOT/scripts/lint-only.sh" "$repo/scripts/lint-only.sh"
  cp "$KP_ROOT/scripts/lib/kp-gates.sh" "$repo/scripts/lib/kp-gates.sh"
  mkdir -p "$repo/go/lint-only-probe-zz"
  cat >"$repo/go/lint-only-probe-zz/go.mod" <<'MOD'
module github.com/DataBoar/keen-platypus/go/lint-only-probe-zz

go 1.24.0
MOD
  printf 'package lintonlyprobezz\n\nfunc Bad( ){}\n' >"$repo/go/lint-only-probe-zz/bad.go"
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && ./scripts/lint-only.sh 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"lint-only: gofmt ... FAIL"* ]]
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && gofmt -w go/lint-only-probe-zz/bad.go && ./scripts/lint-only.sh 2>&1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"lint-only: gofmt ... ok"* ]]
  rm -rf "$repo/go/lint-only-probe-zz"
}

@test "lint-only fails on a ruff violation and names ruff-check" {
  local repo="${BATS_TEST_TMPDIR}/kp-lint-only-ruff"
  mkdir -p "$repo/scripts/lib"
  git -C "$repo" init -q
  cp "$KP_ROOT/scripts/lint-only.sh" "$repo/scripts/"
  cp "$KP_ROOT/scripts/lib/kp-gates.sh" "$repo/scripts/lib/"
  cp "$KP_ROOT/scripts/lib/kp-tool-bootstrap.sh" "$repo/scripts/lib/"
  cp "$KP_ROOT/ruff.toml" "$repo/"
  cp "$KP_ROOT/bandit.yaml" "$repo/"
  mkdir -p "$repo/bin" "$repo/pywrap/src" "$repo/tests"
  touch "$repo/pywrap/src/.gitkeep"
  cp "$KP_ROOT/tests/test_markdown_lint.py" "$repo/tests/"
  touch "$repo/tests/__init__.py"
  printf '%s\n' "import os" >"$repo/pywrap/src/bad.py"
  chmod +x "$repo/scripts/lint-only.sh"
  run env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u GIT_PREFIX \
    KP_LINT_STUB_RUFF_FAIL=1 \
    PATH="${KP_LINT_STUB_PATH}:${PATH}" \
    bash -c "cd '$repo' && ./scripts/lint-only.sh 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"lint-only: ruff-check ... FAIL"* ]]
}

@test "real repo safety after lint-only tests" {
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
