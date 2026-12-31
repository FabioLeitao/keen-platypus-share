#!/usr/bin/env bash
# Build the one install tree every release channel ships (issue #369): the wheel payload,
# deb, rpm, Arch and Void packages. It mirrors the repo-relative paths, so each native tool
# finds its siblings, skills, rules and data with the lookup it already has.
#
# Files enter by allowlist and only when tracked by git: nothing untracked (keys/, local
# databases, build leftovers) can reach a package.
#
# usage: scripts/release/stage-tree.sh [OUT]   (default: dist/stage/linux-amd64)
#   KP_STAGE_ALLOW_DIRTY=1  stage uncommitted work, for local trials only
set -Eeuo pipefail
CALLER_PWD="$PWD"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OUT="${1:-$ROOT/dist/stage/linux-amd64}"
case "$OUT" in /*) ;; *) OUT="$CALLER_PWD/$OUT" ;; esac
MUSL=x86_64-unknown-linux-musl

die() {
  echo "stage-tree: $*" >&2
  exit 1
}

[[ "$(uname -s)-$(uname -m)" == Linux-x86_64 ]] || die "só linux x86_64 por enquanto"
[[ -z "${KP_LICENSE_TEST_BUILD:-}" ]] || die "KP_LICENSE_TEST_BUILD ligado: um pacote nunca leva o build de teste da licença"
for tool in go cargo fpc strip objdump git; do
  command -v "$tool" >/dev/null 2>&1 || die "falta $tool"
done
[[ ! -e "$OUT" ]] || die "$OUT já existe; apague antes, para não misturar versões"

COMMIT="$(git rev-parse HEAD)"
DIRTY=false
if [[ -n "$(git status --porcelain)" ]]; then
  [[ "${KP_STAGE_ALLOW_DIRTY:-}" == 1 ]] || die "árvore com mudança não commitada"
  DIRTY=true
fi

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/kp-stage.XXXXXX")"
trap 'rm -rf -- "${WORK:?}"' EXIT
mkdir -p "$OUT"

# Tracked data and dispatchers.
git ls-files -z -- bin skills rules schemas templates data docs/man contrib \
  pywrap/src LICENSE go/kp-template-scan/nuclei.lock.json \
  go/kp-recon/go.mod go/kp-redact/go.mod go/kp-cred-check/go.mod |
  tar --null --files-from=- -cf - | tar -xf - -C "$OUT"

# `kp` and `kp-tui` exist as wheel entry points only; system packages need them in bin/ too.
sed 's/kp-redact/kp-tui/g; s#go/kp-tui#tui#' bin/kp-redact >"$OUT/bin/kp-tui"
sed 's/^""".*/"""kp: umbrella dispatcher (ADR-0008)."""/; s/import dispatch /import main_kp /; s/raise SystemExit(dispatch("kp-redact"))/main_kp()/' \
  bin/kp-redact >"$OUT/bin/kp"
for want in 'kp-tui:dispatch("kp-tui")' 'kp:    main_kp()'; do
  grep -qF -- "${want#*:}" "$OUT/bin/${want%%:*}" ||
    die "bin/kp-redact mudou de forma; ajuste a geração de bin/${want%%:*}"
done

# Go: CGO off gives static binaries with no libc floor.
LDFLAGS="-s -w -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Commit=${COMMIT} -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Dirty=${DIRTY}"
build_go() { # module dir, binary, package
  mkdir -p "$OUT/$1"
  (cd "$1" && CGO_ENABLED=0 go build -trimpath -ldflags "$LDFLAGS" -o "$OUT/$1/$2" "$3")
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

# Rust: musl only. The gnu build inherits the build host's glibc (2.39 was seen).
for crate in kp-notify-webhook kp-notify-signal kp-otel; do
  (cd "rust/$crate" && KP_BUILD_COMMIT="$COMMIT" KP_BUILD_DIRTY="$DIRTY" \
    CARGO_TARGET_DIR="$WORK/cargo" cargo build --locked --release --target "$MUSL")
  install -D -m 0755 "$WORK/cargo/$MUSL/release/$crate" "$OUT/rust/$crate/target/release/$crate"
done

# FPC: links the host libc dynamically, checked below.
printf '%s\n' 'const' "  KpBuildCommit = '${COMMIT}';" "  KpBuildDirty = '${DIRTY}';" >fpc/common/kpbuildstamp.inc
# shellcheck source=scripts/lib/kp-fpc-flags.sh
source scripts/lib/kp-fpc-flags.sh
kp_fpc_base_flags
mkdir -p "$WORK/units"
for src in fpc/kp-*/kp_*.pas fpc/zero-review/zero_review.pas; do
  dir="$(dirname "$src")"
  mkdir -p "$OUT/$dir"
  fpc "${KP_FPC_BASE_FLAGS[@]}" -Fu"$ROOT/fpc/common" -dKP_BUILD_STAMP -FU"$WORK/units" \
    -FE"$OUT/$dir" "$src" >"$WORK/fpc.log" 2>&1 || {
    tail -30 "$WORK/fpc.log" >&2
    die "fpc falhou em $src"
  }
done
find "$OUT/fpc" -type f ! -perm -u+x -delete

# What ships must run on the oldest supported glibc and must not carry a private key.
MAX_GLIBC=2.34
while IFS= read -r -d '' f; do
  [[ "$(head -c4 "$f" | od -An -tx1 | tr -d ' ')" == 7f454c46 ]] || continue
  strip --strip-unneeded "$f"
  need="$(objdump -T "$f" 2>/dev/null | grep -oE 'GLIBC_[0-9.]+' | sort -Vu | tail -1 | cut -d_ -f2 || true)"
  if [[ -n "$need" && "$(printf '%s\n%s\n' "$need" "$MAX_GLIBC" | sort -V | tail -1)" != "$MAX_GLIBC" ]]; then
    die "$f exige glibc $need, acima de $MAX_GLIBC"
  fi
done < <(find "$OUT" -type f -perm -u+x -print0)
if grep -rlE -e '-----BEGIN [A-Z ]*PRIVATE KEY-----' "$OUT/skills" "$OUT/rules" "$OUT/data" \
  "$OUT/templates" "$OUT/contrib" "$OUT/schemas"; then
  die "chave privada na árvore"
fi
if find "$OUT" -type f \( -name '*.go' -o -name '*.pas' -o -name '*.rs' -o -name '*.key' \) | grep .; then
  die "código-fonte ou chave na árvore"
fi

# Every public command must resolve to a binary inside the tree.
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$OUT/pywrap/src" python3 - "$OUT" <<'PY'
import sys
from pathlib import Path
from keen_platypus.dispatch import _REPO_CANDIDATES, _candidate_in

root = Path(sys.argv[1])
missing = [t for t in _REPO_CANDIDATES if _candidate_in(t, root) is None]
missing += [f"bin/{p.name}" for p in (root / "bin").iterdir() if p.name not in {*_REPO_CANDIDATES, "kp"}]
if missing:
    sys.exit(f"stage-tree: sem binário na árvore: {', '.join(missing)}")
PY

chmod -R u=rwX,go=rX "$OUT"
chmod 0755 "$OUT"/bin/*
echo "stage-tree: ok $OUT ($(du -sh "$OUT" | cut -f1), commit ${COMMIT:0:12}, dirty=$DIRTY)"
