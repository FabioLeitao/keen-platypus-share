#!/usr/bin/env bash
# Shared lint/docs gates for check-all.sh, .githooks/pre-commit, and scripts/lint-only.sh.
# Sourced only — never execute directly. Callers must set REPO_ROOT (or let helpers infer it).
# shellcheck shell=bash

kp_gates_ensure_repo_root() {
  if [[ -z "${REPO_ROOT:-}" ]]; then
    REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
  fi
}

# --- shellcheck ---
# Usage: kp_gate_shellcheck --all
#    or: kp_gate_shellcheck path [path...]   (no paths → success / nothing to do)
kp_gate_shellcheck() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd shellcheck "sudo apt install shellcheck" || return 1
    local f files=()
    while IFS= read -r -d '' f; do
      case "$(head -n1 "$f")" in
        *python*) continue ;;
      esac
      files+=("$f")
    done < <(find "$REPO_ROOT/bin" -maxdepth 1 -type f -perm -u+x -print0)
    ((${#files[@]})) || return 0
    shellcheck --severity=warning "${files[@]}"
    return
  fi
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd shellcheck "sudo apt install shellcheck" || return 1
  shellcheck --severity=warning "$@"
}

# --- ruff ---
kp_gate_ruff_check() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd ruff "pipx install ruff==0.16.9 (see SETUP.md)" || return 1
    ruff check "$REPO_ROOT"
    return
  fi
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd ruff "pipx install ruff==0.16.9 (see SETUP.md)" || return 1
  ruff check "$@"
}

kp_gate_ruff_format() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd ruff "pipx install ruff==0.16.9 (see SETUP.md)" || return 1
    ruff format --check "$REPO_ROOT"
    return
  fi
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd ruff "pipx install ruff==0.16.9 (see SETUP.md)" || return 1
  ruff format --check "$@"
}

# --- bandit ---
kp_gate_bandit() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd bandit "pipx install bandit==1.9.4 (see SETUP.md)" || return 1
    bandit -c "$REPO_ROOT/bandit.yaml" -r \
      "$REPO_ROOT/pywrap/src" "$REPO_ROOT/scripts" "$REPO_ROOT/scripts/lib"
    return
  fi
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd bandit "pipx install bandit==1.9.4 (see SETUP.md)" || return 1
  bandit -c "$REPO_ROOT/bandit.yaml" -q "$@"
}

# --- markdown + docs guards (repo-wide tests; staged markdown only gates whether pre-commit runs them) ---
kp_gate_markdown_lint() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd python3 "sudo apt install python3" || return 1
    python3 -m unittest tests.test_markdown_lint -q
    return
  fi
  # Staged mode: caller passes at least one staged path; run full markdown lint suite.
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 -m unittest tests.test_markdown_lint -q
}

kp_gate_docs_guards() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" != "--all" && $# -eq 0 ]]; then
    return 0
  fi
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 -m unittest discover -s "$REPO_ROOT/tests" -p 'test_docs_*.py' -q
}

# --- plans / ADR index ---
kp_gate_plans_hub() {
  kp_gates_ensure_repo_root
  [[ "${1:-}" == "--all" || $# -gt 0 ]] || return 0
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 "$REPO_ROOT/scripts/plans_hub_sync.py" --check
}

kp_gate_plans_stats() {
  kp_gates_ensure_repo_root
  [[ "${1:-}" == "--all" || $# -gt 0 ]] || return 0
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 "$REPO_ROOT/scripts/plans-stats.py" --check
}

kp_gate_adr_readme_index() {
  kp_gates_ensure_repo_root
  [[ "${1:-}" == "--all" || $# -gt 0 ]] || return 0
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 -m unittest discover -s "$REPO_ROOT/pywrap/tests" -q -p 'test_adr_readme_index.py'
}

# Classify staged paths (pre-commit); echoes nothing, sets associative flags via namerefs.
kp_gates_staged_has_markdown() {
  local path
  for path in "$@"; do
    case "$path" in
      *.md | *.mdc) return 0 ;;
    esac
  done
  return 1
}

kp_gates_staged_has_plans_or_adr() {
  local path
  for path in "$@"; do
    case "$path" in
      docs/plans/PLANS_HUB.md | docs/plans/* | docs/adr/*) return 0 ;;
    esac
  done
  return 1
}

kp_gates_staged_bandit_python() {
  # Prints NUL-delimited paths (use while read -d '').
  local path
  for path in "$@"; do
    case "$path" in
      pywrap/src/*.py) printf '%s\0' "$path" ;;
      scripts/lib/*.py) printf '%s\0' "$path" ;;
      scripts/*.py) printf '%s\0' "$path" ;;
    esac
  done
}

kp_gates_staged_shell_targets() {
  # Caller must cd to REPO_ROOT; paths are repo-relative (same as pre-commit).
  local path
  for path in "$@"; do
    case "$path" in
      bin/kp-* | bin/zero-review | scripts/*.sh)
        if [[ -f "$path" ]] && head -n1 "$path" | grep -q python; then
          continue
        fi
        [[ -f "$path" ]] && printf '%s\0' "$path"
        ;;
    esac
  done
}

kp_gates_staged_python() {
  local path
  for path in "$@"; do
    case "$path" in
      *.py) printf '%s\0' "$path" ;;
    esac
  done
}

kp_gates_staged_go() {
  local path
  for path in "$@"; do
    case "$path" in
      *.go) printf '%s\0' "$path" ;;
    esac
  done
}

# --- gofmt (rewrite modules + tui/) ---
# Usage: kp_gate_gofmt --all
#    or: kp_gate_gofmt path/to/file.go [path...]   (repo-relative; no paths → success)
kp_gate_gofmt() {
  kp_gates_ensure_repo_root
  if [[ "${1:-}" == "--all" ]]; then
    kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
    local dir unformatted
    for dir in "$REPO_ROOT"/go/*/ "$REPO_ROOT/tui/"; do
      [[ -f "${dir}go.mod" ]] || continue
      unformatted=$(cd "$dir" && gofmt -l .)
      if [[ -n "$unformatted" ]]; then
        echo "gofmt: unformatted files in ${dir}:" >&2
        echo "$unformatted" >&2
        return 1
      fi
    done
    return 0
  fi
  if (($# == 0)); then
    return 0
  fi
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  local path gofiles=()
  for path in "$@"; do
    case "$path" in
      *.go) gofiles+=("$path") ;;
    esac
  done
  ((${#gofiles[@]})) || return 0
  unformatted=$(cd "$REPO_ROOT" && gofmt -l "${gofiles[@]}")
  if [[ -n "$unformatted" ]]; then
    echo "gofmt: unformatted staged Go file(s):" >&2
    echo "$unformatted" >&2
    return 1
  fi
}
