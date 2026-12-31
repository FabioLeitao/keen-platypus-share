#!/usr/bin/env bash
# Install the .xbps in a clean Void glibc container, without the checkout, run it and remove it (#369).
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPO="$ROOT/dist/void"
ENGINE="${KP_CONTAINER_CMD:-podman}"
IMAGE="${KP_VOID_IMAGE:-ghcr.io/void-linux/void-glibc@sha256:7eb55c4f61cd20f71945769737252f65a9b247bbbd66d899e7080bac5326f243}"

die() {
  echo "smoke-void: $*" >&2
  exit 2
}
fail() {
  echo "smoke-void: FALHOU: $*" >&2
  exit 1
}

while [[ $# -gt 0 ]]; do
  case "$1" in
  --repo) REPO="${2:?--repo exige um diretório}" && shift 2 ;;
  -h | --help)
    echo "uso: smoke-void.sh [--repo DIR]"
    exit 0
    ;;
  *) die "argumento desconhecido: $1" ;;
  esac
done

[[ -f "$REPO/x86_64-repodata" ]] || die "sem repositório xbps em $REPO; rode scripts/release/build-void.sh"
command -v "$ENGINE" >/dev/null || die "$ENGINE não encontrado"
REPO="$(cd "$REPO" && pwd)"

# --userns=host: root in the container even where containers.conf says keep-id.
ctr="$("$ENGINE" run -d --userns=host --security-opt label=disable -v "$REPO:/repo:ro" "$IMAGE" sleep 1800)"
trap '"$ENGINE" rm -f -t 0 "$ctr" >/dev/null' EXIT

as_root() { "$ENGINE" exec -i "$ctr" "$@"; }
as_user() { "$ENGINE" exec -i -u nobody -e HOME=/tmp -w /tmp "$ctr" "$@"; }

as_root xbps-install -Syu xbps >/dev/null
as_root xbps-install -Sy -R /repo keen-platypus >/dev/null
echo "instalado: $(as_root xbps-query -p pkgver keen-platypus) $(as_root xbps-query -p pkgver glibc) $(as_root xbps-query -p pkgver python3)"

rc=0
out="$(as_user kp-health --help </dev/null 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"uso: kp-health"* ]] || fail "kp-health --help: código $rc: $out"
echo "ok: kp-health --help (código 0)"

# Telemetry is on by default. There is no collector here, so kp-otel must warn and keep the result.
rc=0
out="$(printf 'linha visivel\npassword=hunter2-segredo\n' | as_user kp kp-redact 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"linha visivel"* && "$out" == *"[REDACTED:"* && "$out" != *hunter2* ]] ||
  fail "kp kp-redact: código $rc: $out"
[[ "$out" == *"kp-otel: aviso"*"run preservado"* ]] || fail "kp-otel não rodou: $out"
echo "ok: kp kp-redact redigiu a senha e manteve o resto; kp-otel rodou e avisou a falta do coletor (código 0)"

rc=0
out="$(as_user kp-recon --help </dev/null 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"uso: kp-recon"* ]] || fail "kp-recon --help: código $rc: $out"
echo "ok: kp-recon --help (código 0)"

rc=0
out="$(as_user kp-tui --help </dev/null 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"uso: kp-tui"* ]] || fail "kp-tui --help: código $rc: $out"
echo "ok: kp-tui --help (código 0)"

out="$(as_user kp-doctor </dev/null 2>&1)" || true
[[ "$out" == *"[ok] path kp-health"* && "$out" != *"PATH resolve"* ]] || fail "kp-doctor: $out"
echo "ok: kp-doctor reconhece os comandos instalados"

# Every packaged command is in /usr/bin and answers --version from its own native binary.
# As root, so that Python leaves __pycache__. `kp` is the umbrella and was exercised above.
count=0
for cmd in $(as_root ls /usr/lib/keen-platypus/bin); do
  [[ "$cmd" != kp ]] || continue
  rc=0
  out="$(as_root env KP_RUN_NO_OTEL=1 "/usr/bin/$cmd" --version </dev/null 2>&1)" || rc=$?
  [[ "$rc" == 0 && "$out" == *"kp-build "* ]] || fail "$cmd --version: código $rc: $out"
  count=$((count + 1))
done
echo "ok: $count comandos respondem --version"

as_root xbps-remove -Ry keen-platypus >/dev/null
diff="$("$ENGINE" diff "$ctr")"
left="$(grep -E 'keen-platypus|/kp(-|$)|zero-review' <<<"$diff" || true)"
[[ -z "$left" ]] || fail "sobrou depois da remoção: $left"
echo "ok: remoção limpa"
echo "smoke-void: PASSOU"
