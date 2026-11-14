# shellcheck shell=bash
# Prove that a bats run really executed the suite (used by scripts/run-kp-tests.sh).
# A `bats` earlier on PATH that exits 0 without running anything used to pass the
# hermetic gate with "0s wall time"; an exit code alone cannot tell the two apart.

# kp_bats_verify_tap FILE
# Returns 0 when FILE (TAP output) holds a plan `1..N` with N > 0 and exactly N
# `ok` / `not ok` result lines. Otherwise names the reason on stderr and returns 1.
kp_bats_verify_tap() {
  local file="${1:-}" planned ran
  if [[ -z "$file" || ! -r "$file" ]]; then
    echo "kp-bats-verify: bats did not run the suite (no TAP output at '${file}')" >&2
    return 1
  fi
  planned="$(sed -n -E 's/^1\.\.([0-9]+)$/\1/p' "$file" | head -n 1)"
  ran="$(grep -c -E '^(ok|not ok) [0-9]+' "$file" || true)"
  if [[ -z "$planned" || "$planned" -eq 0 || "$ran" -eq 0 ]]; then
    echo "kp-bats-verify: bats did not run the suite (plan='${planned:-none}', results=${ran})" >&2
    return 1
  fi
  if ((ran != planned)); then
    echo "kp-bats-verify: bats planned ${planned} tests but ran ${ran}" >&2
    return 1
  fi
  return 0
}

# kp_bats_verify_exit RC FILE
# The exit code and the TAP output must agree: a bats that exited 0 while its output
# holds a failed test is not trusted. A non-zero RC is left to the caller, which
# already fails on it.
kp_bats_verify_exit() {
  local rc="${1:-1}" file="${2:-}" failed
  failed="$(grep -c -E '^not ok [0-9]+' "$file" 2>/dev/null || true)"
  if ((rc == 0 && failed > 0)); then
    echo "kp-bats-verify: bats exited 0 but reported ${failed} failed test(s)" >&2
    return 1
  fi
  return 0
}
