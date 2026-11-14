#!/usr/bin/env bash
# Fast lint/docs ritual over the whole repo (issue #84 / Q-wrappers).
# Read-only — no auto-fix. Same gates as kp-gates.sh --all (pre-commit subset, repo-wide).
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT" || exit

# shellcheck source=scripts/lib/kp-tool-bootstrap.sh
source "$REPO_ROOT/scripts/lib/kp-tool-bootstrap.sh"
# shellcheck source=scripts/lib/kp-gates.sh
source "$REPO_ROOT/scripts/lib/kp-gates.sh"

usage() {
  cat <<'EOF'
Usage: ./scripts/lint-only.sh [--staged] [--help]

Runs shared lint/docs gates (shellcheck, ruff, bandit, gofmt, markdown lint,
docs policy guards, plans hub/stats drift, ADR README index). Does not stop
at the first failure; exits non-zero if any gate failed.

  --staged   gofmt checks only staged .go paths (for pre-commit parity);
             other gates still scan the whole repository.

For auto-fix hints, read the lint-only: fix with: lines on failure.
Full pre-push authority: ./scripts/check-all.sh --fast
EOF
}

staged_mode=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --staged)
      staged_mode=1
      shift
      ;;
    *)
      echo "lint-only: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

_log="$(mktemp)"
trap 'rm -f "$_log"' EXIT
failures=0

_lint_gate() {
  local name="$1" fix_hint="$2"
  shift 2
  if "$@" >"$_log" 2>&1; then
    echo "lint-only: ${name} ... ok"
    return 0
  fi
  echo "lint-only: ${name} ... FAIL" >&2
  if [[ -s "$_log" ]]; then
    tail -40 "$_log" >&2
  fi
  if [[ -n "$fix_hint" ]]; then
    echo "lint-only: fix with: ${fix_hint}" >&2
  fi
  failures=1
  return 0
}

_lint_gate shellcheck "" kp_gate_shellcheck --all
_lint_gate ruff-check "ruff check --fix <files> (or edit Python)" kp_gate_ruff_check --all
_lint_gate ruff-format "ruff format <files>" kp_gate_ruff_format --all
if ((staged_mode)); then
  lint_staged=()
  while IFS= read -r -d '' path; do
    lint_staged+=("$path")
  done < <(git diff --cached --name-only -z --diff-filter=ACMR)
  go_staged=()
  while IFS= read -r -d '' path; do
    go_staged+=("$path")
  done < <(kp_gates_staged_go "${lint_staged[@]}")
  if ((${#go_staged[@]} > 0)); then
    _lint_gate gofmt "gofmt -w <files>" kp_gate_gofmt "${go_staged[@]}"
  else
    echo "lint-only: gofmt ... skipped: nothing staged"
  fi
else
  _lint_gate gofmt "gofmt -w . (inside each go/*/ module and tui/)" kp_gate_gofmt --all
fi
_lint_gate bandit "" kp_gate_bandit --all
_lint_gate markdown-lint "python3 scripts/fix_markdown_sonar.py" kp_gate_markdown_lint --all
_lint_gate docs-guards "" kp_gate_docs_guards --all
_lint_gate plans-hub-sync "python3 scripts/plans_hub_sync.py --write" kp_gate_plans_hub --all
_lint_gate plans-stats "python3 scripts/plans-stats.py --write" kp_gate_plans_stats --all
_lint_gate adr-readme-index "" kp_gate_adr_readme_index --all

if ((failures)); then
  exit 1
fi
exit 0
