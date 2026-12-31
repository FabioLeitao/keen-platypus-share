#!/usr/bin/env bash
# Build the platform wheel from the staged install tree (#369, #345). Never an sdist: the
# package ships binaries, not source (#544). Uploading is the operator's step.
#
# usage: scripts/release/build-wheel.sh [STAGE_TREE]   (default: dist/stage/linux-amd64)
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
STAGE="$(realpath -e "${1:-$ROOT/dist/stage/linux-amd64}")"
OUT="$ROOT/dist/release"
mkdir -p "$OUT"

KP_STAGE_TREE="$STAGE" uv build --wheel --out-dir "$OUT" "$ROOT/pywrap"
VERSION="$(python3 -c 'import sys,tomllib; print(tomllib.load(open(sys.argv[1],"rb"))["project"]["version"])' "$ROOT/pywrap/pyproject.toml")"
WHEEL="$OUT/keen_platypus-${VERSION}-py3-none-manylinux_2_34_x86_64.whl"
[[ -f "$WHEEL" ]] || {
  echo "build-wheel: a wheel de plataforma não saiu: $WHEEL" >&2
  exit 1
}

# Install it away from any checkout and run it: what a user gets, not what the repo has.
WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/kp-wheel.XXXXXX")"
trap 'rm -rf -- "${WORK:?}"' EXIT
python3 - "$WHEEL" <<'PY'
import sys
import zipfile

names = zipfile.ZipFile(sys.argv[1]).namelist()
bad = [n for n in names if n.endswith((".go", ".pas", ".rs", ".key"))]
if bad:
    sys.exit(f"build-wheel: código-fonte ou chave na wheel: {bad}")
PY
python3 -m venv "$WORK/venv"
"$WORK/venv/bin/pip" install --quiet --no-index --no-deps "$WHEEL"
cd "$WORK"
export KP_RUN_NO_OTEL=1
env -u KP_ROOT -u KP_NATIVE_BIN "$WORK/venv/bin/kp-health" --help >/dev/null
got="$(printf 'visible line\n' | env -u KP_ROOT -u KP_NATIVE_BIN "$WORK/venv/bin/kp-redact")"
[[ "$got" == "visible line" ]] || {
  echo "build-wheel: kp-redact instalado devolveu: $got" >&2
  exit 1
}
echo "build-wheel: ok $WHEEL ($(du -h "$WHEEL" | cut -f1))"
