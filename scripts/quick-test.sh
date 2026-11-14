#!/usr/bin/env bash
# Run one test file with condensed output (issue #84 / Q-wrappers).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT" || exit

FILTER=""
targets=()

usage() {
  cat <<'EOF'
Usage: ./scripts/quick-test.sh <target>... [--filter REGEX]

Run a single bats file or Python unittest module with condensed output
(last 15 lines of tool output plus exit code).

Targets:
  path/to/test.bats              → bats (optional --filter for one test name)
  tests/test_*.py                → python3 -m unittest tests.test_<name>
  pywrap/tests/test_*.py         → python3 -m unittest discover in that directory

Examples:
  ./scripts/quick-test.sh tests/bats/kp_lint_only.bats
  ./scripts/quick-test.sh tests/bats/kp_pre_commit_hook.bats --filter 'ruff violation'
  ./scripts/quick-test.sh tests/test_markdown_lint.py
  ./scripts/quick-test.sh pywrap/tests/test_adr_readme_index.py
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --filter)
      [[ $# -ge 2 ]] || {
        echo "quick-test: --filter requires a regex argument" >&2
        exit 2
      }
      FILTER="$2"
      shift 2
      ;;
    *)
      targets+=("$1")
      shift
      ;;
  esac
done

if ((${#targets[@]} == 0)); then
  echo "quick-test: at least one target path is required" >&2
  usage >&2
  exit 2
fi

_quick_condensed() {
  local label="$1"
  shift
  local log ec=0
  log="$(mktemp)"
  if ! "$@" >"$log" 2>&1; then
    ec=$?
  fi
  echo "quick-test: ${label} (exit ${ec})"
  if [[ -s "$log" ]]; then
    tail -15 "$log"
  fi
  rm -f "$log"
  return "$ec"
}

_resolve_target() {
  local t="$1"
  if [[ -f "$t" ]]; then
    printf '%s' "$(cd "$(dirname "$t")" && pwd)/$(basename "$t")"
    return 0
  fi
  if [[ -f "$REPO_ROOT/$t" ]]; then
    printf '%s' "$REPO_ROOT/$t"
    return 0
  fi
  echo "quick-test: target not found: $t" >&2
  return 1
}

failures=0
for raw in "${targets[@]}"; do
  path="$(_resolve_target "$raw")" || {
    failures=1
    continue
  }
  base="$(basename "$path")"
  case "$base" in
    *.bats)
      cmd=(bats)
      if [[ -n "$FILTER" ]]; then
        cmd+=(--filter "$FILTER")
      fi
      cmd+=("$path")
      if ! _quick_condensed "$raw" "${cmd[@]}"; then
        failures=1
      fi
      ;;
    test_*.py)
      if [[ "$path" == "$REPO_ROOT/pywrap/tests/"* ]]; then
        discover_dir="$(dirname "$path")"
        if ! _quick_condensed "$raw" python3 -m unittest discover -s "$discover_dir" -q -p "$base"; then
          failures=1
        fi
      elif [[ "$path" == "$REPO_ROOT/tests/"* ]]; then
        rel="${path#"$REPO_ROOT"/}"
        module="${rel%.py}"
        module="${module//\//.}"
        if ! _quick_condensed "$raw" python3 -m unittest -q "$module"; then
          failures=1
        fi
      else
        echo "quick-test: unsupported Python test path: $raw" >&2
        failures=1
      fi
      ;;
    *)
      echo "quick-test: unsupported target type: $raw" >&2
      failures=1
      ;;
  esac
done

if ((failures)); then
  exit 1
fi
exit 0
