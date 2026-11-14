#!/usr/bin/env bash
# Shared git hooksPath guard for check-all (issue #84 / pre-hook slice).
# shellcheck shell=bash

kp_run_git_hooks_installed_gate() {
  local root="${1:-${REPO_ROOT:-}}"
  if [[ -z "$root" ]]; then
    echo "kp_run_git_hooks_installed_gate: REPO_ROOT unset" >&2
    return 1
  fi
  if [[ "${CI:-}" == "true" ]]; then
    return 0
  fi
  if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    return 0
  fi
  local hp
  hp="$(git -C "$root" config --get core.hooksPath || true)"
  if [[ "$hp" != ".githooks" ]]; then
    echo "check-all: git hooks not installed. Run: ./scripts/install-hooks.sh" >&2
    return 1
  fi
  local h
  for h in pre-commit pre-push; do
    if [[ ! -x "$root/.githooks/$h" ]]; then
      echo "check-all: .githooks/$h missing or not executable. Run: ./scripts/install-hooks.sh" >&2
      return 1
    fi
  done
}
