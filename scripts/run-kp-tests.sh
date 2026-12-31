#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Origin keen-platypus#80 / #356. Hermetic bats gate only (the
# "run-kp-tests: Ns wall time" line before "OK: kp-* hermetic"), not the
# ci-parity room. 9ca8e958 (#273): Latitude i5, 160–276 s; GitHub runner ~108 s.
# Clean samples from the Cursor terminal logs: 2026-10-02/03 — 148, 154, 155,
# 150, 161, 155, 174 s; 2026-10-09 UTC on T14-Leitao — 175, 197, 217, 240 s.
# The 193 s and 196 s runs at 2026-10-09 01:02Z and 01:03Z ran in parallel
# and are excluded. Clean N=11, median 161 s, max 240 s. The default is that
# max plus 20 s. KP_TEST_MAX_WALL_SEC remains the per-host override.
# 2026-11-12, T14-Leitao (i7-1365U, 380 tests, load1 under 1.5): the same serial
# suite took 310 s with the OS power profile on power-saver and 181 s on
# performance. The test files had not changed since 2026-10-09, so the host
# profile was the cause, not suite growth. Do not raise the cap for a slow host.
# The suite now runs across files in parallel (see KP_BATS_JOBS below): 154 s
# with --jobs 4 on the same power-saver host. The cap stayed 260 s.
# 2026-11-26, GitHub runner (ubuntu-24.04, jobs=2, 548 tests, PR #521): 268 s
# and 281 s (rerun of the same job). The suite grew from 380 to 548 tests since
# the 2026-11-12 sample, so this is suite growth on the CI runner, not a slow
# host. Cap = the slower run plus ~80 s.
MAX_WALL_SEC="${KP_TEST_MAX_WALL_SEC:-360}"

if ! command -v bats >/dev/null 2>&1; then
  echo "run-kp-tests: bats não encontrado (apt install bats)" >&2
  exit 1
fi

# Where the temp files go (keen-platypus#463). bats 1.11 ignores BATS_TMPDIR from the
# environment and sets it to ${TMPDIR:-/tmp}, so the old `export BATS_TMPDIR=...` here
# never took effect: the suite always wrote to /tmp. Now the bats run alone gets
# TMPDIR, TMP and TEMP set to a directory of its own (kp_run_tmp_hygiene below),
# which the tests and the binaries they run both see. That directory sits under
# KP_TEST_TMP_BASE: BATS_TMPDIR when the caller sets it (ci-parity.sh keeps the
# host cache there), else $HOME/.cache/bats-tmp, on disk, because the hermetic
# tests clone the full repo and /tmp is often a small tmpfs. The run fails listing
# whatever the suite left there, any name, and the directory is always removed.
KP_TEST_TMP_BASE="${BATS_TMPDIR:-$HOME/.cache/bats-tmp}"
mkdir -p "$KP_TEST_TMP_BASE"

# CI does not set KP_RUN_NO_OTEL. Inheriting a developer opt-out skips the
# default kp-otel wrap, so stdout/stderr regressions never fail locally (PR #354).
if [[ "${KP_RUN_NO_OTEL:-}" == "1" ]]; then
  echo "run-kp-tests: KP_RUN_NO_OTEL=1 herdado do shell — ignorado; o CI não define isso" >&2
fi
unset KP_RUN_NO_OTEL

# Bats point KP_LICENSE_CHECK_BIN and KP_SAGE_REMORA_DIR at stubs.
# The release build ignores both. This is the explicit test build:
# private -FU, and -B so a later release build cannot reuse these units.
export KP_LICENSE_TEST_BUILD=1
"$ROOT/scripts/build-native-bins.sh"

# The trusted gitleaks scan needs the pinned 8.30.1 binary (the `git`
# subcommand). The bats job does not install gitleaks; this is the same
# download check-all uses. Distro gitleaks has no `git` command.
# shellcheck source=scripts/lib/kp-tool-bootstrap.sh
source "$ROOT/scripts/lib/kp-tool-bootstrap.sh"
kp_ensure_gitleaks

# Dispatch resolves rust/kp-otel/target/release/kp-otel first. CI builds it
# before this script; a --fast run that skips build-native-bins.sh would not.
if ! command -v cargo >/dev/null 2>&1; then
  echo "run-kp-tests: cargo ausente — o wrap do kp-otel não pode ser reproduzido" >&2
  exit 1
fi
echo "run-kp-tests: cargo build --release (kp-otel)" >&2
(cd "$ROOT/rust/kp-otel" && cargo build --release)

# Run the files in parallel, never the tests inside one file: the tests of a file use
# fixed paths when a file shares one, and 3 of 380 failed on 2026-11-12 when --jobs also
# split a file; across files only, 4 of 4 runs passed. Different files also share the
# run's TMPDIR, so if one flakes, KP_BATS_JOBS=1 runs serially. The cap of 4 keeps a many-core host from starving its other work.
# shellcheck source=scripts/lib/kp-bats-verify.sh
source "$ROOT/scripts/lib/kp-bats-verify.sh"
# 2026-12-31: the default was nproc, so 2 on the GitHub runner. The same tree took 341 s in one run and
# 378 s in the next, over the 360 s cap with no failed test: single files spend up to 80 s waiting on
# simulated deadlines, not on the CPU. Four files at a time overlap those waits. The cap did not change.
BATS_JOBS="${KP_BATS_JOBS:-4}"
if (( BATS_JOBS > 4 )); then BATS_JOBS=4; fi
bats_args=(-r --formatter tap)
if (( BATS_JOBS > 1 )); then
  if ! command -v parallel >/dev/null 2>&1; then
    echo "run-kp-tests: GNU parallel não encontrado (apt install parallel); KP_BATS_JOBS=1 roda em série" >&2
    exit 1
  fi
  bats_args+=(--jobs "$BATS_JOBS" --no-parallelize-within-files)
fi

# shellcheck source=scripts/lib/kp-tmp-hygiene.sh
source "$ROOT/scripts/lib/kp-tmp-hygiene.sh"
# The TAP file stays outside the directory the detector examines.
tap="$(mktemp "$KP_TEST_TMP_BASE/run-kp-tests.XXXXXX")"
KP_TMP_HYGIENE_DIR=""
cleanup() {
  rm -f "$tap"
  if [[ -n "$KP_TMP_HYGIENE_DIR" && -d "$KP_TMP_HYGIENE_DIR" ]]; then
    chmod -R u+w "$KP_TMP_HYGIENE_DIR"
    rm -rf "$KP_TMP_HYGIENE_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

bats_rc=0
run_suite() {
  bats "${bats_args[@]}" "$ROOT/tests/bats" | tee "$tap"
  bats_rc="${PIPESTATUS[0]}"
}

start=$SECONDS
hygiene_rc=0
TMPDIR="$KP_TEST_TMP_BASE" kp_run_tmp_hygiene "run-kp-tests" run_suite || hygiene_rc=$?
elapsed=$((SECONDS - start))

echo "run-kp-tests: ${elapsed}s wall time (jobs=${BATS_JOBS})"
# An exit code alone cannot tell a real run from a stub bats that exits 0.
kp_bats_verify_tap "$tap" || exit 1
kp_bats_verify_exit "$bats_rc" "$tap" || exit 1
if (( elapsed > MAX_WALL_SEC )); then
  echo "run-kp-tests: FALHA — suite excedeu ${MAX_WALL_SEC}s (design hermético)" >&2
  exit 1
fi
if ((bats_rc == 0 && hygiene_rc != 0)); then
  echo "run-kp-tests: FALHA — a suíte deixou entradas no TMPDIR da execução (lista acima; keen-platypus#463)" >&2
  exit 1
fi
exit "$bats_rc"
