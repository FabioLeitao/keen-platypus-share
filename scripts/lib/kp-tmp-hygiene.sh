# shellcheck shell=bash
# keen-platypus#461 (5.2): a test run must not leave entries in the temp dir.
# 34 check-all runs left 4.6 GB and 2,343 kp-* items in /tmp; nothing failed.
# keen-platypus#463 (5.3): any name counts, not just kp-*, and the whole bats
# suite runs under this detector (scripts/run-kp-tests.sh).

# The one tolerated name, declared only here. tests/bats/test_helper.bash's setup
# recreates kp-health-state at the same path in every test: one fixed shared dir
# that never grows (tests/bats/kp_tmp_hygiene.bats proves it). Every other
# entry is a leak; fix it at its source, never by adding a name here.
KP_TMP_HYGIENE_FIXED=(kp-health-state)

# kp_tmp_hygiene_left DIR
# Prints every entry at the top of DIR, any name, dotfiles included, except the
# tolerated one, sorted.
kp_tmp_hygiene_left() {
  local -a skip=()
  local name
  for name in "${KP_TMP_HYGIENE_FIXED[@]}"; do skip+=(! -name "$name"); done
  find "$1" -mindepth 1 -maxdepth 1 "${skip[@]}" -printf '%f\n' | LC_ALL=C sort
}

# kp_run_tmp_hygiene LABEL CMD [ARGS...]
# Runs CMD with TMPDIR, TMP and TEMP set to a fresh directory under the caller's
# TMPDIR, then lists what CMD left at its top. Returns CMD's status when CMD
# failed, 1 when it passed but left entries behind, 0 otherwise. The directory
# is removed in every case (chmod u+w first: Go marks module cache dirs
# read-only). KP_TMP_HYGIENE_DIR names it while CMD runs, so a caller's
# signal trap can remove it too.
kp_run_tmp_hygiene() {
  local label="$1"
  shift
  local dir rc=0 left
  # The caller's `|| rc=$?` turns set -e off in here: a failed mktemp must stop it explicitly, or
  # CMD would run with an empty TMPDIR (writing to /tmp) and pass unchecked (keen-platypus#471).
  if ! dir="$(mktemp -d "${TMPDIR:-/tmp}/tmp-hygiene.XXXXXX")" || [[ -z "$dir" || ! -d "$dir" ]]; then
    echo "${label}: mktemp -d falhou em ${TMPDIR:-/tmp}; nada foi rodado nem conferido (keen-platypus#471)" >&2
    return 1
  fi
  # shellcheck disable=SC2034 # read by the caller's signal trap (run-kp-tests.sh)
  KP_TMP_HYGIENE_DIR="$dir"
  # FPC GetTempDir reads TEMP, then TMP, then TMPDIR: set all three.
  TMPDIR="$dir" TMP="$dir" TEMP="$dir" "$@" || rc=$?
  left="$(kp_tmp_hygiene_left "$dir")"
  chmod -R u+w "$dir"
  rm -rf "$dir"
  # shellcheck disable=SC2034 # read by the caller's signal trap (run-kp-tests.sh)
  KP_TMP_HYGIENE_DIR=""
  if [[ -n "$left" ]]; then
    echo "${label}: $(wc -l <<<"$left") entradas ficaram no TMPDIR (keen-platypus#461, #463):" >&2
    sed 's/^/  /' <<<"$left" >&2
    if ((rc == 0)); then
      rc=1
    fi
  fi
  return "$rc"
}
