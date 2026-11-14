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
# with --jobs 4 on the same power-saver host. The cap stays 260 s.
MAX_WALL_SEC="${KP_TEST_MAX_WALL_SEC:-260}"

if ! command -v bats >/dev/null 2>&1; then
  echo "run-kp-tests: bats não encontrado (apt install bats)" >&2
  exit 1
fi

# Hermetic tests clone the full repo under BATS_TMPDIR (kp_lint_only, kp_clone_test_repo, …).
# Default /tmp is often a small tmpfs; a full check-all can fill it and git clone fails with
# exit 128 ("No space left on device") — misread as gofmt/lint failures. Prefer disk under $HOME.
export BATS_TMPDIR="${BATS_TMPDIR:-$HOME/.cache/bats-tmp}"
mkdir -p "$BATS_TMPDIR"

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
# fixed paths under BATS_TMPDIR (kp-tshark-stub.log, kp-lynx/kp.db, stage45/in.json), and
# 3 of 380 failed on 2026-11-12 when --jobs also split a file; across files only, 4 of 4
# runs passed. Different files also share BATS_TMPDIR, so if one flakes, KP_BATS_JOBS=1
# runs serially. The cap of 4 keeps a many-core host from starving its other work.
# shellcheck source=scripts/lib/kp-bats-verify.sh
source "$ROOT/scripts/lib/kp-bats-verify.sh"
BATS_JOBS="${KP_BATS_JOBS:-$(nproc 2>/dev/null || echo 1)}"
if (( BATS_JOBS > 4 )); then BATS_JOBS=4; fi
bats_args=(-r --formatter tap)
if (( BATS_JOBS > 1 )); then
  if ! command -v parallel >/dev/null 2>&1; then
    echo "run-kp-tests: GNU parallel não encontrado (apt install parallel); KP_BATS_JOBS=1 roda em série" >&2
    exit 1
  fi
  bats_args+=(--jobs "$BATS_JOBS" --no-parallelize-within-files)
fi

tap="$(mktemp "$BATS_TMPDIR/run-kp-tests.XXXXXX")"
trap 'rm -f "$tap"' EXIT

start=$SECONDS
rc=0
bats "${bats_args[@]}" "$ROOT/tests/bats" | tee "$tap" || rc="${PIPESTATUS[0]}"
elapsed=$((SECONDS - start))

echo "run-kp-tests: ${elapsed}s wall time (jobs=${BATS_JOBS})"
# An exit code alone cannot tell a real run from a stub bats that exits 0.
kp_bats_verify_tap "$tap" || exit 1
kp_bats_verify_exit "$rc" "$tap" || exit 1
if (( elapsed > MAX_WALL_SEC )); then
  echo "run-kp-tests: FALHA — suite excedeu ${MAX_WALL_SEC}s (design hermético)" >&2
  exit 1
fi
exit "$rc"
