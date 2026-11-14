#!/usr/bin/env bash
# Cross-compile KP natives and record evidence (issue #138). Never assume.
# Host run of foreign binaries is not claimed — file(1) + compile rc only unless GOOS matches host.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist/cross-compile"
REPORT="$ROOT/dist/cross-compile-report.md"
mkdir -p "$OUT"
: >"$REPORT"
echo "# KP cross-compile evidence" >>"$REPORT"
echo >>"$REPORT"
echo "Host: $(uname -s) $(uname -m)  Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$REPORT"
echo >>"$REPORT"
echo '| Artifact | Target | Compile | file(1) | Host-run |' >>"$REPORT"
echo '|---|---|---|---|---|' >>"$REPORT"

record() {
  local art="$1" tgt="$2" compile="$3" fileout="$4" run="$5"
  fileout="${fileout//$'\n'/; }"
  printf '| `%s` | %s | %s | %s | %s |\n' "$art" "$tgt" "$compile" "$fileout" "$run" >>"$REPORT"
}

HOST_GOOS="$(go env GOOS 2>/dev/null || echo unknown)"
HOST_GOARCH="$(go env GOARCH 2>/dev/null || echo unknown)"
COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
DIRTY=false
if ! git -C "$ROOT" diff --quiet HEAD 2>/dev/null ||
  ! git -C "$ROOT" diff --cached --quiet HEAD 2>/dev/null; then
  DIRTY=true
fi
GO_LDFLAGS="-X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Commit=${COMMIT} -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Dirty=${DIRTY}"

try_go() {
  local dir="$1" name="$2" goos="$3" goarch="$4"
  local pkg="${5:-.}"
  local dest="$OUT/${name}-${goos}-${goarch}"
  [[ "$goos" == windows ]] && dest="${dest}.exe"
  local compile="FAIL" fileout="n/a" run="not-run"
  if (cd "$ROOT/$dir" && GOOS="$goos" GOARCH="$goarch" CGO_ENABLED=0 go build -ldflags "$GO_LDFLAGS" -o "$dest" "$pkg"); then
    compile="ok"
    fileout="$(file -b "$dest" 2>/dev/null || echo 'file(1) missing')"
    if [[ "$goos" == "$HOST_GOOS" && "$goarch" == "$HOST_GOARCH" ]]; then
      # stdin from /dev/null so filters like kp-redact (no --help) do not hang.
      if "$dest" --help </dev/null >/dev/null 2>&1 || "$dest" -h </dev/null >/dev/null 2>&1 || "$dest" </dev/null >/dev/null 2>&1; then
        run="ran (nonzero/help ok)"
      else
        run="exit $? (binary started)"
      fi
    fi
  fi
  record "$name" "${goos}/${goarch}" "$compile" "$fileout" "$run"
}

if command -v go >/dev/null 2>&1; then
  for tgt in \
    linux/amd64 linux/arm64 \
    darwin/amd64 darwin/arm64 \
    windows/amd64 windows/arm64 \
    freebsd/amd64 solaris/amd64
  do
    try_go go/kp-recon kp-recon "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-layer-c kp-layer-c "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-redact kp-redact "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-issue-prep kp-issue-prep "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-diff-prep kp-diff-prep "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-base-receipt kp-base-receipt "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-acp kp-acp "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-cred-check kp-cred-check "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-publish kp-publish "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-vuln-scan kp-vuln-scan "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-template-scan kp-template-scan "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-cve-lookup kp-cve-lookup "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-stage4 kp-stage4 "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-receipt-validate kp-receipt-validate "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-release-verify kp-release-verify "${tgt%/*}" "${tgt#*/}"
    try_go go/kp-inventory kp-inventory "${tgt%/*}" "${tgt#*/}" ./cmd/kp-inventory
    try_go go/kp-baseline kp-baseline "${tgt%/*}" "${tgt#*/}" ./cmd/kp-baseline
    try_go go/kpconfigguard kp-config-guard "${tgt%/*}" "${tgt#*/}" ./cmd/kp-config-guard
    try_go go/kp-code-security kp-code-security "${tgt%/*}" "${tgt#*/}" ./cmd/kp-code-security
  done
else
  echo "go ausente — skip Go matrix" >>"$REPORT"
fi

try_rust() {
  local crate="$1" triple="$2"
  local dest_dir="$ROOT/rust/${crate}/target/${triple}/release"
  local compile="FAIL" fileout="n/a" run="not-run"
  if rustup target add "$triple" >/dev/null 2>&1 && \
     (cd "$ROOT/rust/$crate" && KP_BUILD_COMMIT="$COMMIT" KP_BUILD_DIRTY="$DIRTY" cargo build --release --target "$triple"); then
    compile="ok"
    local bin="$dest_dir/$crate"
    [[ -f "${bin}.exe" ]] && bin="${bin}.exe"
    fileout="$(file -b "$bin" 2>/dev/null || echo 'no file(1)')"
    cp -f "$bin" "$OUT/${crate}-${triple}" 2>/dev/null || \
      cp -f "${bin}.exe" "$OUT/${crate}-${triple}.exe" 2>/dev/null || true
  fi
  record "$crate" "$triple" "$compile" "$fileout" "$run"
}

if command -v cargo >/dev/null 2>&1 && command -v rustup >/dev/null 2>&1; then
  for crate in kp-notify-webhook kp-notify-signal kp-otel; do
    try_rust "$crate" x86_64-unknown-linux-gnu
    try_rust "$crate" x86_64-unknown-linux-musl || true
    try_rust "$crate" aarch64-unknown-linux-gnu || true
    # No cross-linker for these triples on ubuntu-latest, so they always fail.
    # Revisit if we actually need the artifacts.
    # try_rust "$crate" x86_64-apple-darwin || true
    # try_rust "$crate" aarch64-apple-darwin || true
    # try_rust "$crate" x86_64-pc-windows-gnu || true
    # try_rust "$crate" x86_64-unknown-freebsd || true
    # try_rust "$crate" x86_64-unknown-illumos || true
  done
else
  echo "cargo/rustup ausente — skip Rust matrix" >>"$REPORT"
fi

try_fpc() {
  local target_flag="$1" label="$2"
  local compile="FAIL" fileout="n/a" run="not-run"
  local tmp
  tmp="$(mktemp -d)"
  printf '%s\n' 'const' "  KpBuildCommit = '${COMMIT}';" "  KpBuildDirty = '${DIRTY}';" >"$ROOT/fpc/common/kpbuildstamp.inc"
  if (cd "$ROOT/fpc/kp-health" && fpc -Mobjfpc -Scghi -O1 -Fu"$ROOT/fpc/common" -dKP_BUILD_STAMP $target_flag -FE"$tmp" kp_health.pas); then
    compile="ok"
    fileout="$(file -b "$tmp/kp_health" "$tmp/kp_health.exe" 2>/dev/null | tr '\n' ';' || true)"
    if [[ -z "$target_flag" ]]; then
      if "$tmp/kp_health" --help >/dev/null 2>&1; then
        run="--help ok"
      fi
    fi
  fi
  record "kp_health" "$label" "$compile" "$fileout" "$run"
  rm -rf "$tmp"
}

if command -v fpc >/dev/null 2>&1; then
  try_fpc "" "host $(uname -s)"
  try_fpc "-Twin64" "win64 (cross)"
  try_fpc "-Tlinux" "linux (explicit)"
else
  echo "fpc ausente — skip FPC" >>"$REPORT"
fi

echo >>"$REPORT"
echo "Go/FPC/Rust cells marked FAIL were attempted on this host; do not treat them as supported without a passing row." >>"$REPORT"
echo "Host-run of FreeBSD/Solaris binaries is out of scope for this slice (cross-compile + file(1) only; follow-up issue for real exec)." >>"$REPORT"
echo "Wrote $REPORT"
cat "$REPORT"
