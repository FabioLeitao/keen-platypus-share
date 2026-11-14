#!/usr/bin/env bash
# Two compiles, one output directory. The first is the test build. The second
# uses the release flags from scripts/lib/kp-fpc-flags.sh. With -B it rebuilds
# and the helper is empty. Without -B it reuses the test unit and exits 1.
set -euo pipefail
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
lib=${KP_FPC_FLAGS_LIB:-$root/scripts/lib/kp-fpc-flags.sh}
# shellcheck source=scripts/lib/kp-fpc-flags.sh
source "$lib"
kp_fpc_base_flags
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -a "$root/fpc/common" "$work/common"
cp "$root/fpc/tests/release_ignores_license_env.pas" "$work/release_ignores_license_env.pas"
export KP_LICENSE_CHECK_BIN="$work/stub"
export KP_SAGE_REMORA_DIR="$work/remora"
mkdir -p "$work/out"
fpc -Mobjfpc -Scghi -O1 -dKP_LICENSE_TEST_OVERRIDE -Fu"$work/common" -FE"$work/out" "$work/release_ignores_license_env.pas" >/dev/null
fpc "${KP_FPC_BASE_FLAGS[@]}" -Fu"$work/common" -FE"$work/out" "$work/release_ignores_license_env.pas" >/dev/null
"$work/out/release_ignores_license_env"
