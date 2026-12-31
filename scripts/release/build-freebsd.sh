#!/bin/sh
# Build the native FreeBSD package (pkg) for the release of issue #369. Publishes nothing.
# Run it on FreeBSD amd64, as any user, with: pkg install fpc go127 rust python3
#
# usage: scripts/release/build-freebsd.sh [OUT]   (default: dist/packages)
#   KP_SOURCE_COMMIT=SHA    source is a `git archive` export, with no .git directory
#   KP_STAGE_ALLOW_DIRTY=1  package uncommitted work, for local trials only
#   KP_GO                   Go command (default: go, then go127)
#   SOURCE_DATE_EPOCH       default: time of the commit; required with KP_SOURCE_COMMIT
set -eu
CALLER_PWD="$PWD"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="${1:-$ROOT/dist/packages}"
case "$OUT" in /*) ;; *) OUT="$CALLER_PWD/$OUT" ;; esac
PREFIX=/usr/local
APP="$PREFIX/lib/keen-platypus"

die() {
  echo "build-freebsd: $*" >&2
  exit 1
}

[ "$(uname -s)-$(uname -m)" = FreeBSD-amd64 ] || die "só FreeBSD amd64"
[ -z "${KP_LICENSE_TEST_BUILD:-}" ] || die "KP_LICENSE_TEST_BUILD ligado: um pacote nunca leva o build de teste da licença"
GO="${KP_GO:-$(command -v go || command -v go127 || true)}"
[ -n "$GO" ] || die "falta go"
for tool in cargo fpc strip pkg python3; do
  command -v "$tool" >/dev/null 2>&1 || die "falta $tool"
done

VERSION="$(sed -n '/^\[project\]/,/^\[/s/^version *= *"\(.*\)"$/\1/p' pywrap/pyproject.toml)"
echo "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || die "versão inesperada em pywrap/pyproject.toml: '$VERSION'"

umask 022
WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/kp-freebsd.XXXXXX")"
trap 'rm -rf -- "${WORK:?}"' EXIT
trap 'exit 1' HUP INT TERM

# Same allowlist as stage-tree.sh. Read before the build, so no build output gets in.
DIRTY=false
set -- bin skills rules schemas templates data docs/man contrib pywrap/src LICENSE \
  go/kp-template-scan/nuclei.lock.json go/kp-recon/go.mod go/kp-redact/go.mod go/kp-cred-check/go.mod
if [ -n "${KP_SOURCE_COMMIT:-}" ]; then
  [ ! -e .git ] || die "KP_SOURCE_COMMIT é só para fonte exportado, sem .git"
  [ -n "${SOURCE_DATE_EPOCH:-}" ] || die "defina SOURCE_DATE_EPOCH junto com KP_SOURCE_COMMIT"
  COMMIT="$KP_SOURCE_COMMIT"
  find "$@" -type d -name __pycache__ -prune -o ! -type d -print >"$WORK/files"
else
  command -v git >/dev/null 2>&1 || die "falta git"
  COMMIT="$(git rev-parse HEAD)"
  if [ -n "$(git status --porcelain)" ]; then
    [ "${KP_STAGE_ALLOW_DIRTY:-}" = 1 ] || die "árvore com mudança não commitada"
    DIRTY=true
  fi
  git ls-files -- "$@" >"$WORK/files"
  SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git log -1 --format=%ct)}"
fi
echo "$COMMIT" | grep -Eq '^[0-9a-f]{40}$' || die "commit inválido: '$COMMIT'"

STAGE="$WORK/root"
TREE="$STAGE$APP"
mkdir -p "$TREE" "$STAGE$PREFIX/bin" "$WORK/units"
tar -cf "$WORK/files.tar" -T "$WORK/files"
tar -xf "$WORK/files.tar" -C "$TREE"

# Go: the same flags as stage-tree.sh.
LDFLAGS="-s -w -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Commit=$COMMIT -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Dirty=$DIRTY"
build_go() { # module dir, binary, package
  mkdir -p "$TREE/$1"
  (cd "$1" && CGO_ENABLED=0 "$GO" build -trimpath -ldflags "$LDFLAGS" -o "$TREE/$1/$2" "$3")
}
for t in kp-recon kp-layer-c kp-redact kp-issue-prep kp-diff-prep kp-base-receipt kp-acp \
  kp-cred-check kp-publish kp-vuln-scan kp-template-scan kp-cve-lookup kp-stage4 \
  kp-license-check kp-receipt-validate kp-release-verify; do
  build_go "go/$t" "$t" .
done
for t in kp-inventory kp-baseline kp-code-security; do
  build_go "go/$t" "$t" "./cmd/$t"
done
build_go go/kpconfigguard kp-config-guard ./cmd/kp-config-guard
build_go tui kp-tui .

for crate in kp-notify-webhook kp-notify-signal kp-otel; do
  (cd "rust/$crate" && KP_BUILD_COMMIT="$COMMIT" KP_BUILD_DIRTY="$DIRTY" \
    CARGO_TARGET_DIR="$WORK/cargo" cargo build --locked --release)
  mkdir -p "$TREE/rust/$crate/target/release"
  install -m 0755 "$WORK/cargo/release/$crate" "$TREE/rust/$crate/target/release/$crate"
done

# The flags of scripts/lib/kp-fpc-flags.sh, which is bash only.
printf '%s\n' 'const' "  KpBuildCommit = '$COMMIT';" "  KpBuildDirty = '$DIRTY';" >fpc/common/kpbuildstamp.inc
for src in fpc/kp-*/kp_*.pas fpc/zero-review/zero_review.pas; do
  dir="$(dirname "$src")"
  mkdir -p "$TREE/$dir"
  fpc -Mobjfpc -Scghi -O1 -B -Fu"$ROOT/fpc/common" -dKP_BUILD_STAMP -FU"$WORK/units" \
    -FE"$TREE/$dir" "$src" >"$WORK/fpc.log" 2>&1 || {
    tail -30 "$WORK/fpc.log" >&2
    die "fpc falhou em $src"
  }
done
find "$TREE/fpc" -type f ! -perm -u+x -delete
find "$TREE/fpc" "$TREE/rust" -type f -exec strip {} +

if grep -rlE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$TREE/skills" "$TREE/rules" "$TREE/data" \
  "$TREE/templates" "$TREE/contrib" "$TREE/schemas"; then
  die "chave privada na árvore"
fi
if find "$TREE" -type f \( -name '*.go' -o -name '*.pas' -o -name '*.rs' -o -name '*.key' \) | grep .; then
  die "código-fonte ou chave na árvore"
fi

# Every public command must resolve to a binary inside the tree.
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$TREE/pywrap/src" python3 - "$TREE" <<'PY'
import sys
from pathlib import Path
from keen_platypus.dispatch import _REPO_CANDIDATES, _candidate_in

root = Path(sys.argv[1])
missing = [t for t in _REPO_CANDIDATES if _candidate_in(t, root) is None]
missing += [f"bin/{p.name}" for p in (root / "bin").iterdir() if p.name not in _REPO_CANDIDATES]
if missing:
    sys.exit(f"build-freebsd: sem binário na árvore: {', '.join(missing)}")
PY

chmod -R u=rwX,go=rX "$TREE"
chmod 0755 "$TREE"/bin/*
for cmd in "$TREE"/bin/*; do
  ln -s "../lib/keen-platypus/bin/${cmd##*/}" "$STAGE$PREFIX/bin/${cmd##*/}"
done
mkdir -p "$STAGE$PREFIX/share/licenses/keen-platypus-$VERSION"
install -m 0644 LICENSE "$STAGE$PREFIX/share/licenses/keen-platypus-$VERSION/LICENSE"

(cd "$STAGE$PREFIX" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort) >"$WORK/plist"
cat >"$WORK/manifest" <<EOF
name: keen-platypus
origin: security/keen-platypus
version: "$VERSION"
prefix: $PREFIX
comment: "Local DevSecOps sidecar: recon and code review commands"
desc: "Keen Platypus (KP), local DevSecOps sidecar. Recon and code review commands that run on your own machine."
maintainer: contact@databoar.com.br
www: https://github.com/DataBoar/keen-platypus
categories: [security]
licenselogic: single
licenses: [KP-Proprietary]
deps: {
  python3: {origin: lang/python3, version: "$(pkg query %v python3)"}
}
scripts: {
  pre-deinstall: "rm -rf -- $APP/pywrap/src/keen_platypus/__pycache__"
}
messages: [{
  message: "Optional tools: pkg install git nmap curl sqlite3 gh nikto lynis"
}]
EOF
mkdir -p "$OUT"
pkg create -t "$SOURCE_DATE_EPOCH" -M "$WORK/manifest" -p "$WORK/plist" -r "$STAGE" -o "$OUT"
echo "build-freebsd: ok (commit $(echo "$COMMIT" | cut -c1-12), dirty=$DIRTY)"
sha256 "$OUT/keen-platypus-$VERSION.pkg"
