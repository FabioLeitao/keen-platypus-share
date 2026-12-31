#!/usr/bin/env bash
# Build the Void Linux glibc x86_64 package (.xbps) from the staged tree (#369).
# xbps-create runs in an official Void container with no network. See packaging/void/README.md.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE="$ROOT/dist/stage/linux-amd64"
OUT="$ROOT/dist/void"
REVISION="${KP_VOID_REVISION:-1}"
ENGINE="${KP_CONTAINER_CMD:-podman}"
IMAGE="${KP_VOID_IMAGE:-ghcr.io/void-linux/void-glibc@sha256:7eb55c4f61cd20f71945769737252f65a9b247bbbd66d899e7080bac5326f243}"

die() {
  echo "build-void: $*" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  --stage) STAGE="${2:?--stage exige um diretório}" && shift 2 ;;
  --out) OUT="${2:?--out exige um diretório}" && shift 2 ;;
  -h | --help)
    echo "uso: build-void.sh [--stage DIR] [--out DIR]"
    exit 0
    ;;
  *) die "argumento desconhecido: $1" ;;
  esac
done

[[ -f "$STAGE/bin/kp-health" && -f "$STAGE/LICENSE" ]] ||
  die "árvore ausente ou incompleta em $STAGE; rode scripts/release/stage-tree.sh"
command -v "$ENGINE" >/dev/null || die "$ENGINE não encontrado"

meta="$(python3 "$ROOT/packaging/void/xbps_meta.py" "$ROOT/pywrap/pyproject.toml" "$STAGE")"
{ read -r version && read -r depends; } <<<"$meta"
pkgver="keen-platypus-${version}_${REVISION}"

mkdir -p "$OUT"
STAGE="$(cd "$STAGE" && pwd)"
OUT="$(cd "$OUT" && pwd)"

# --userns=host: root in the container even where containers.conf says keep-id.
# shellcheck disable=SC2016 # the variables expand inside the container
"$ENGINE" run --rm --userns=host --network none --security-opt label=disable \
  -v "$STAGE:/stage:ro" -v "$ROOT/packaging/void:/void:ro" -v "$OUT:/out" \
  -e PKGVER="$pkgver" -e DEPENDS="$depends" "$IMAGE" /bin/sh -euc '
lib=/dest/usr/lib/keen-platypus
mkdir -p "$lib" /dest/usr/bin /dest/usr/share/licenses/keen-platypus
cp -r /stage/. "$lib/"
rm -rf "$lib/pywrap/src/keen_platypus/__pycache__"
chmod -R u=rwX,go=rX /dest
chmod 755 "$lib"/bin/*
cp "$lib/LICENSE" /dest/usr/share/licenses/keen-platypus/LICENSE
for cmd in "$lib"/bin/*; do
  ln -s "/usr/lib/keen-platypus/bin/${cmd##*/}" "/dest/usr/bin/${cmd##*/}"
done
install -m 755 /void/REMOVE /dest/REMOVE
cd /out
xbps-create -q -A x86_64 -n "$PKGVER" -D "$DEPENDS" \
  -s "Keen Platypus, local DevSecOps sidecar" \
  -H "https://github.com/DataBoar/keen-platypus" \
  -l "custom:Proprietary" -m "Data Boar <contact@databoar.com.br>" /dest
xbps-rindex -f -a "/out/$PKGVER.x86_64.xbps"
'
echo "build-void: $OUT/$pkgver.x86_64.xbps (depende de: $depends)"
