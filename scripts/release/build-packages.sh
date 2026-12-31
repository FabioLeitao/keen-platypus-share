#!/usr/bin/env bash
# Build the deb, rpm and archlinux packages from the staged tree. Publishes nothing.
#
#   scripts/release/build-packages.sh [--stage DIR] [--out DIR]
#
# Env: KP_NFPM (nfpm binary), SOURCE_DATE_EPOCH (default: time of the last commit).
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
STAGE="$ROOT/dist/stage/linux-amd64"
OUT="$ROOT/dist/packages"
MAX_GLIBC=2.34

die() {
  echo "build-packages: $*" >&2
  exit 1
}

while (($#)); do
  case "$1" in
    --stage) STAGE="${2:?--stage exige um diretório}"; shift 2 ;;
    --out) OUT="${2:?--out exige um diretório}"; shift 2 ;;
    -h | --help) sed -n '2,6s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) die "opção desconhecida: $1" ;;
  esac
done

[[ -d "$STAGE" ]] || die "árvore não encontrada: $STAGE (rode scripts/release/stage-tree.sh)"
for need in LICENSE bin/kp bin/kp-health bin/kp-recon bin/kp-redact bin/zero-review \
  pywrap/src/keen_platypus/dispatch.py; do
  [[ -f "$STAGE/$need" ]] || die "falta na árvore: $need"
done
command -v readelf >/dev/null || die "readelf não encontrado (instale binutils)"
NFPM="${KP_NFPM:-$(command -v nfpm || echo "$HOME/.local/bin/nfpm")}"
[[ -x "$NFPM" ]] || die "nfpm não encontrado (defina KP_NFPM)"

VERSION="$(sed -n '/^\[project\]/,/^\[/s/^version *= *"\(.*\)"$/\1/p' "$ROOT/pywrap/pyproject.toml")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "versão inesperada em pywrap/pyproject.toml: '$VERSION'"

# The product ships compiled only (#544).
sources="$(find "$STAGE" -type f \( -name '*.go' -o -name '*.rs' -o -name '*.pas' -o -name '*.lpr' \) -print)"
[[ -z "$sources" ]] || die "código-fonte nativo na árvore: ${sources//$'\n'/ }"

# A binary that needs a newer glibc installs fine and then fails to start on the older distros.
too_new=""
while IFS= read -r -d '' f; do
  [[ "$(head -c4 "$f" | od -An -tx1 | tr -d ' ')" == 7f454c46 ]] || continue
  # Static binaries have no version section and give an empty result.
  need="$(LC_ALL=C readelf --version-info "$f" | sed -n 's/.*Name: GLIBC_\([0-9.]*\).*/\1/p' | sort -V | tail -n1)"
  [[ -n "$need" ]] || continue
  if [[ "$(printf '%s\n' "$need" "$MAX_GLIBC" | sort -V | tail -n1)" != "$MAX_GLIBC" ]]; then
    too_new+=" ${f#"$STAGE"/} (GLIBC_$need)"
  fi
done < <(find "$STAGE" -type f -print0)
[[ -z "$too_new" ]] || die "binário exige glibc acima de $MAX_GLIBC:$too_new"

mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
WORK="$(mktemp -d "$OUT/.work.XXXXXX")"
trap 'rm -rf -- "${WORK:?}"' EXIT

# nfpm copies the modes it finds, and a umask of 027 would ship files only root can read.
cp -a "$STAGE" "$WORK/tree"
find "$WORK/tree" -name '*.pyc' -type f -delete
find "$WORK/tree" -name __pycache__ -type d -empty -delete
chmod -R u=rwX,go=rX "$WORK/tree"
chmod 0755 "$WORK"/tree/bin/*
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct)}"
export SOURCE_DATE_EPOCH
find "$WORK/tree" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +

cp "$ROOT/packaging/nfpm.yaml" "$ROOT/packaging/scripts/preremove.sh" "$WORK/"
for cmd in "$WORK"/tree/bin/*; do
  name="${cmd##*/}"
  printf '  - src: /usr/lib/keen-platypus/bin/%s\n    dst: /usr/bin/%s\n    type: symlink\n' \
    "$name" "$name" >>"$WORK/nfpm.yaml"
done

export KP_PKG_VERSION="$VERSION"
mkdir "$WORK/out"
for packager in deb rpm archlinux; do
  (cd "$WORK" && "$NFPM" package --config nfpm.yaml --packager "$packager" --target out/)
done
rm -f -- "$OUT"/keen-platypus[_-]*
mv "$WORK"/out/* "$OUT/"
(cd "$OUT" && sha256sum keen-platypus[_-]*)
