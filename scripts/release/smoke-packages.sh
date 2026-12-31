#!/usr/bin/env bash
# Install each package in a clean container, use it, remove it. No checkout inside.
#
#   scripts/release/smoke-packages.sh [--packages DIR] [distro...]
#
# Two containers at a time (KP_SMOKE_JOBS changes it).
# Distros: debian12 debian13 ubuntu2404 rocky9 alma9 fedora leap16 tumbleweed arch
# (default: all). Logs go to DIR/smoke-logs. Images this run pulls are removed at the end.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PKGS="$ROOT/dist/packages"
ALL=(debian12 debian13 ubuntu2404 rocky9 alma9 fedora leap16 tumbleweed arch)
declare -A IMAGE=(
  [debian12]=docker.io/library/debian:12
  [debian13]=docker.io/library/debian:13
  [ubuntu2404]=docker.io/library/ubuntu:24.04
  [rocky9]=docker.io/library/rockylinux:9
  [alma9]=docker.io/library/almalinux:9
  [fedora]=docker.io/library/fedora:latest
  [leap16]=docker.io/opensuse/leap:16.0
  [tumbleweed]=docker.io/opensuse/tumbleweed:latest
  [arch]=docker.io/library/archlinux:latest
)

die() {
  echo "smoke-packages: $*" >&2
  exit 2
}

distros=()
while (($#)); do
  case "$1" in
    --packages) PKGS="${2:?--packages exige um diretório}"; shift 2 ;;
    -h | --help) sed -n '2,8s/^# \{0,1\}//p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) [[ -n "${IMAGE[$1]:-}" ]] || die "distro desconhecida: $1"; distros+=("$1"); shift ;;
  esac
done
((${#distros[@]})) || distros=("${ALL[@]}")
command -v podman >/dev/null || die "podman não encontrado"
[[ -d "$PKGS" ]] || die "pacotes não encontrados: $PKGS (rode scripts/release/build-packages.sh)"
PKGS="$(cd "$PKGS" && pwd)"
for ext in deb rpm pkg.tar.zst; do
  compgen -G "$PKGS/keen-platypus*.$ext" >/dev/null || die "falta o pacote .$ext em $PKGS"
done

# Runs inside the container, as root, from stdin.
inner() {
  cat <<'INNER'
set -Eeuo pipefail
fail() { echo "SMOKE-FALHA: $*"; exit 1; }
[[ ! -e /usr/lib/keen-platypus ]] || fail "container não está limpo"
before="$(stat -c %a /usr/bin)"

if command -v apt-get >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q /pkgs/keen-platypus*.deb
  remove() { apt-get remove -y -q keen-platypus; }
elif command -v zypper >/dev/null; then
  zypper --non-interactive install --allow-unsigned-rpm /pkgs/keen-platypus*.rpm
  remove() { zypper --non-interactive remove keen-platypus; }
elif command -v dnf >/dev/null; then
  dnf install -y /pkgs/keen-platypus*.rpm
  remove() { dnf remove -y keen-platypus; }
else
  pacman -Syu --noconfirm
  pacman -U --noconfirm /pkgs/keen-platypus*.pkg.tar.zst
  remove() { pacman -R --noconfirm keen-platypus; }
fi
echo "SMOKE-INFO: $(python3 --version), glibc $(getconf GNU_LIBC_VERSION | cut -d' ' -f2), nmap $(command -v nmap || echo ausente)"
[[ "$(stat -c %a /usr/bin)" == "$before" ]] || fail "o pacote mudou o modo de /usr/bin"

# An ordinary user proves the installed modes; root would read anything.
cd /
mkdir -m 0777 /home/smoke
# Python drops root here because the Fedora image has no setpriv.
as_user() {
  python3 -c 'import os, sys
os.setgroups([]); os.setgid(65534); os.setuid(65534)
os.environ["HOME"] = "/home/smoke"
os.execvp(sys.argv[1], sys.argv[1:])' "$@"
}

as_user python3 -B - <<'PY' || fail "há comando sem binário nativo"
import sys
from pathlib import Path
sys.path.insert(0, "/usr/lib/keen-platypus/pywrap/src")
from keen_platypus.dispatch import resolve_binary
links = [p for p in Path("/usr/bin").iterdir() if str(p.resolve()).startswith("/usr/lib/keen-platypus/bin/")]
missing = sorted(p.name for p in links if p.name != "kp" and resolve_binary(p.name, argv0=p) is None)
print(f"SMOKE-INFO: {len(links)} comandos, sem binário: {missing}")
sys.exit(bool(missing) or not links)
PY

# Runs the command and leaves rc and out set. The dispatcher must find kp-otel too.
run() {
  rc=0
  out="$(as_user "$@" 2>&1)" || rc=$?
  printf '$ %s (rc=%s)\n%s\n' "$*" "$rc" "$out"
  [[ "$out" != *"kp-otel não encontrado"* ]] || fail "$1 rodou sem kp-otel"
}
run kp-health --help
[[ $rc == 0 && "$out" == *"uso: kp-health"* ]] || fail "kp-health --help"

# A local collector proves that kp-otel, on by default, really wraps and exports.
as_user python3 -B - <<'PY' || fail "telemetria não chegou ao coletor"
import http.server, os, subprocess, sys, threading
seen = []
class Collector(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
    def do_POST(self):
        seen.append((self.path, self.rfile.read(int(self.headers["Content-Length"]))))
        self.do_GET()
    def log_message(self, *args):
        pass
srv = http.server.HTTPServer(("127.0.0.1", 0), Collector)
threading.Thread(target=srv.serve_forever, daemon=True).start()
env = dict(os.environ, OTEL_EXPORTER_OTLP_ENDPOINT=f"http://127.0.0.1:{srv.server_port}")
rc = subprocess.run(["kp-health", "--help"], env=env, stdout=subprocess.DEVNULL).returncode
spans = [p for p, body in seen if p == "/v1/traces" and b"kp-health" in body]
print(f"SMOKE-INFO: telemetria: {len(spans)} envio(s) a /v1/traces")
sys.exit(rc or not spans)
PY

token="ghp_$(printf 'A1b2C3%.0s' 1 2 3 4 5 6)"
printf 'host=lab token %s fim\n' "$token" >/home/smoke/in.txt
run sh -c 'kp-redact </home/smoke/in.txt'
[[ $rc == 0 && "$out" == *"host=lab"*"[REDACTED"*fim* && "$out" != *"$token"* ]] || fail "kp-redact"
run sh -c 'kp kp-redact </home/smoke/in.txt'
[[ $rc == 0 && "$out" == *"[REDACTED"* && "$out" != *"$token"* ]] || fail "kp kp-redact"

run kp-tui --help
[[ $rc == 0 && "$out" == *"uso: kp-tui"* ]] || fail "kp-tui --help"

# Give the interface a terminal and look at the screen.
as_user python3 -B - <<'PY' || fail "kp-tui não desenhou a tela"
import os, pty, select, signal, sys, time
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("kp-tui", ["kp-tui"])
screen, end = b"", time.time() + 30
while b"security-recon" not in screen and time.time() < end:
    if select.select([fd], [], [], 0.5)[0]:
        try:
            screen += os.read(fd, 65536)
        except OSError:
            break
os.killpg(pid, signal.SIGKILL)
sys.exit(b"security-recon" not in screen)
PY
echo "SMOKE-INFO: kp-tui abriu a tela num pty"

run kp-recon --help
[[ $rc == 0 && "$out" == *"uso: kp-recon"* ]] || fail "kp-recon --help"

# The /usr/bin symlinks are the installed commands, not shadows of them.
run kp-doctor
[[ "$out" == *"[ok] path kp-health"* && "$out" != *"PATH resolve"* ]] || fail "kp-doctor vê os próprios comandos como sombra"

# As root the dispatcher leaves bytecode in the tree; removal must take it too.
kp-health --help >/dev/null
[[ -d /usr/lib/keen-platypus/pywrap/src/keen_platypus/__pycache__ ]] || echo "SMOKE-INFO: sem __pycache__ para limpar"
remove
left="$(find /usr/lib/keen-platypus /usr/share/doc/keen-platypus /usr/share/licenses/keen-platypus /usr/bin/kp /usr/bin/kp-* /usr/bin/zero-review 2>/dev/null || true)"
[[ -z "$left" ]] || fail "sobrou após a remoção: $left"
echo SMOKE-OK
INNER
}

LOGS="$PKGS/smoke-logs"
mkdir -p "$LOGS"
pulled=()
# shellcheck disable=SC2329 # called by the trap below
cleanup() {
  ((${#pulled[@]} == 0)) || podman rmi "${pulled[@]}" >/dev/null || true
}
trap cleanup EXIT

smoke_one() {
  local d="$1" log="$LOGS/$1.log" rc=0 info
  # Explicit user and namespace: a containers.conf with userns=keep-id would drop root.
  inner | podman run --rm -i --pull=never --userns=host --user 0:0 -v "$PKGS:/pkgs:ro" "${IMAGE[$d]}" bash -s >"$log" 2>&1 || rc=$?
  info="$(sed -n 's/^SMOKE-INFO: //p' "$log" | paste -sd';')"
  if ((rc == 0)) && grep -qx SMOKE-OK "$log"; then
    echo "OK     $d  $info"
  else
    echo "FALHA  $d  rc=$rc $(grep -m1 '^SMOKE-FALHA' "$log" || tail -n1 "$log") (log: $log)"
    return 1
  fi
}

failed=0
running=0
for d in "${distros[@]}"; do
  img="${IMAGE[$d]}"
  if ! podman image exists "$img"; then
    if ! podman pull -q "$img" >"$LOGS/$d.log" 2>&1; then
      echo "FALHA  $d  não baixou $img (log: $LOGS/$d.log)"
      failed=1
      continue
    fi
    pulled+=("$img")
  fi
  if ((running >= ${KP_SMOKE_JOBS:-2})); then
    wait -n || failed=1
    running=$((running - 1))
  fi
  smoke_one "$d" &
  running=$((running + 1))
done
while ((running > 0)); do
  wait -n || failed=1
  running=$((running - 1))
done
exit "$failed"
