#!/usr/bin/env bash
# Build host-native KP binaries used by the Python dispatchers (issue #138).
# Does not compile from Python — ADR-0008.
#
# Operator worktree: ensure real cargo/go on PATH (not tests/fixtures/bin-stubs/cargo).
# Prefer: ./scripts/build-operator-native.sh
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "build-native-bins: falta $1 ($2)" >&2
    return 1
  }
}

need go "https://go.dev/dl/"
need cargo "rustup"
need fpc "fp-compiler"

COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
DIRTY=false
if ! git -C "$ROOT" diff --quiet HEAD 2>/dev/null ||
  ! git -C "$ROOT" diff --cached --quiet HEAD 2>/dev/null; then
  DIRTY=true
fi
GO_LDFLAGS="-X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Commit=${COMMIT} -X github.com/DataBoar/keen-platypus/go/kpbuildstamp.Dirty=${DIRTY}"

(cd "$ROOT/go/kp-recon" && go build -ldflags "$GO_LDFLAGS" -o kp-recon .)
(cd "$ROOT/go/kp-layer-c" && go build -ldflags "$GO_LDFLAGS" -o kp-layer-c .)
(cd "$ROOT/go/kp-redact" && go build -ldflags "$GO_LDFLAGS" -o kp-redact .)
(cd "$ROOT/go/kp-issue-prep" && go build -ldflags "$GO_LDFLAGS" -o kp-issue-prep .)
(cd "$ROOT/go/kp-diff-prep" && go build -ldflags "$GO_LDFLAGS" -o kp-diff-prep .)
(cd "$ROOT/go/kp-base-receipt" && go build -ldflags "$GO_LDFLAGS" -o kp-base-receipt .)
(cd "$ROOT/go/kp-acp" && go build -ldflags "$GO_LDFLAGS" -o kp-acp .)
(cd "$ROOT/go/kp-cred-check" && go build -ldflags "$GO_LDFLAGS" -o kp-cred-check .)
(cd "$ROOT/go/kp-publish" && go build -ldflags "$GO_LDFLAGS" -o kp-publish .)
(cd "$ROOT/go/kp-vuln-scan" && go build -ldflags "$GO_LDFLAGS" -o kp-vuln-scan .)
(cd "$ROOT/go/kp-template-scan" && go build -ldflags "$GO_LDFLAGS" -o kp-template-scan .)
(cd "$ROOT/go/kp-cve-lookup" && go build -ldflags "$GO_LDFLAGS" -o kp-cve-lookup .)
(cd "$ROOT/go/kp-stage4" && go build -ldflags "$GO_LDFLAGS" -o kp-stage4 .)
(cd "$ROOT/go/kp-license-check" && go build -ldflags "$GO_LDFLAGS" -o kp-license-check .)
(cd "$ROOT/go/kp-receipt-validate" && go build -ldflags "$GO_LDFLAGS" -o kp-receipt-validate .)
(cd "$ROOT/go/kp-release-verify" && go build -ldflags "$GO_LDFLAGS" -o kp-release-verify .)
(cd "$ROOT/go/kp-inventory" && go build -ldflags "$GO_LDFLAGS" -o kp-inventory ./cmd/kp-inventory)
(cd "$ROOT/go/kp-baseline" && go build -ldflags "$GO_LDFLAGS" -o kp-baseline ./cmd/kp-baseline)
(cd "$ROOT/go/kpconfigguard" && go build -ldflags "$GO_LDFLAGS" -o kp-config-guard ./cmd/kp-config-guard)
(cd "$ROOT/go/kp-code-security" && go build -ldflags "$GO_LDFLAGS" -o kp-code-security ./cmd/kp-code-security)

build_rust() {
  local crate="$1"
  (
    cd "$ROOT/rust/$crate"
    export KP_BUILD_COMMIT="$COMMIT" KP_BUILD_DIRTY="$DIRTY"
    if rustup target list --installed 2>/dev/null | grep -qx 'x86_64-unknown-linux-musl'; then
      cargo build --release --target x86_64-unknown-linux-musl
    else
      cargo build --release
    fi
  )
}

build_rust kp-notify-webhook
build_rust kp-notify-signal
build_rust kp-otel

printf '%s\n' 'const' "  KpBuildCommit = '${COMMIT}';" "  KpBuildDirty = '${DIRTY}';" >"$ROOT/fpc/common/kpbuildstamp.inc"
# shellcheck source=scripts/lib/kp-fpc-flags.sh
source "$ROOT/scripts/lib/kp-fpc-flags.sh"
kp_fpc_base_flags
FPC_FLAGS=("${KP_FPC_BASE_FLAGS[@]}" -Fu"$ROOT/fpc/common" -dKP_BUILD_STAMP)
if [[ "${KP_LICENSE_TEST_BUILD:-}" == 1 ]]; then
  mkdir -p "$ROOT/fpc/.test-units"
  FPC_FLAGS+=(-dKP_LICENSE_TEST_OVERRIDE -FU"$ROOT/fpc/.test-units")
fi
for pair in \
  kp-harness-setup:kp_harness_setup \
  kp-health:kp_health \
  kp-doctor:kp_doctor \
  kp-status:kp_status \
  zero-review:zero_review \
  kp-layer-a:kp_layer_a \
  kp-stage45:kp_stage45 \
  kp-passive-recon:kp_passive_recon \
  kp-deep-test:kp_deep_test \
  kp-sage-triage:kp_sage_triage \
  kp-lynx-query:kp_lynx_query \
  kp-review:kp_review \
  kp-review-phased:kp_review_phased \
  kp-review-clj-tier0:kp_review_clj_tier0 \
  kp-recon-export:kp_recon_export \
  kp-recon-export-audience:kp_recon_export_audience \
  kp-code-review:kp_code_review \
  kp-code-review-pr-comment:kp_code_review_pr_comment \
  kp-validate:kp_validate
do
  dir="${pair%%:*}"
  bin="${pair##*:}"
  (
    cd "$ROOT/fpc/$dir"
    fpc "${FPC_FLAGS[@]}" -FE"$ROOT/fpc/$dir" "${bin}.pas"
  )
done

(cd "$ROOT/tui" && go build -ldflags "$GO_LDFLAGS" -o kp-tui .)

mkdir -p "$ROOT/bin"
STAMP="$ROOT/bin/.kp-build-stamp"

# Stamp v2 (#227): per-binary sha256 and source dirs for kp-health / dispatch staleness.
# Go binaries: whole go/ tree (any module may import any other under go/).
GO_SOURCES='["go"]'
TUI_SOURCES='["tui","go"]'
STAMP_BIN_JSON=()

rust_release_relpath() {
  local crate="$1"
  if rustup target list --installed 2>/dev/null | grep -qx 'x86_64-unknown-linux-musl'; then
    echo "rust/${crate}/target/x86_64-unknown-linux-musl/release/${crate}"
  else
    echo "rust/${crate}/target/release/${crate}"
  fi
}

stamp_add() {
  local name="$1" relpath="$2" sources_json="$3"
  local abspath="$ROOT/$relpath"
  if [[ ! -f "$abspath" ]]; then
    echo "build-native-bins: binário ausente para carimbo: $relpath" >&2
    exit 1
  fi
  local hash
  hash="$(sha256sum "$abspath" | awk '{print $1}')"
  STAMP_BIN_JSON+=("{\"name\":\"${name}\",\"path\":\"${relpath}\",\"sha256\":\"${hash}\",\"sources\":${sources_json}}")
}

stamp_add_go() {
  stamp_add "$1" "$2" "$GO_SOURCES"
}

stamp_add_fpc() {
  local name="$1" dir="$2" bin="$3"
  stamp_add "$name" "fpc/${dir}/${bin}" "[\"fpc/${dir}\",\"fpc/common\"]"
}

stamp_add_go kp-recon go/kp-recon/kp-recon
stamp_add_go kp-layer-c go/kp-layer-c/kp-layer-c
stamp_add_go kp-redact go/kp-redact/kp-redact
stamp_add_go kp-issue-prep go/kp-issue-prep/kp-issue-prep
stamp_add_go kp-diff-prep go/kp-diff-prep/kp-diff-prep
stamp_add_go kp-base-receipt go/kp-base-receipt/kp-base-receipt
stamp_add_go kp-acp go/kp-acp/kp-acp
stamp_add_go kp-cred-check go/kp-cred-check/kp-cred-check
stamp_add_go kp-publish go/kp-publish/kp-publish
stamp_add_go kp-vuln-scan go/kp-vuln-scan/kp-vuln-scan
stamp_add_go kp-template-scan go/kp-template-scan/kp-template-scan
stamp_add_go kp-cve-lookup go/kp-cve-lookup/kp-cve-lookup
stamp_add_go kp-stage4 go/kp-stage4/kp-stage4
stamp_add_go kp-license-check go/kp-license-check/kp-license-check
stamp_add_go kp-receipt-validate go/kp-receipt-validate/kp-receipt-validate
stamp_add_go kp-release-verify go/kp-release-verify/kp-release-verify
stamp_add_go kp-inventory go/kp-inventory/kp-inventory
stamp_add_go kp-baseline go/kp-baseline/kp-baseline
stamp_add_go kp-config-guard go/kpconfigguard/kp-config-guard
stamp_add_go kp-code-security go/kp-code-security/kp-code-security

for rust_crate in kp-notify-webhook kp-notify-signal kp-otel; do
  stamp_add "$rust_crate" "$(rust_release_relpath "$rust_crate")" "[\"rust/${rust_crate}\"]"
done

stamp_add_fpc kp-harness-setup kp-harness-setup kp_harness_setup
stamp_add_fpc kp-health kp-health kp_health
stamp_add_fpc kp-doctor kp-doctor kp_doctor
stamp_add_fpc kp-status kp-status kp_status
stamp_add_fpc zero-review zero-review zero_review
stamp_add_fpc kp-layer-a kp-layer-a kp_layer_a
stamp_add_fpc kp-stage45 kp-stage45 kp_stage45
stamp_add_fpc kp-passive-recon kp-passive-recon kp_passive_recon
stamp_add_fpc kp-deep-test kp-deep-test kp_deep_test
stamp_add_fpc kp-sage-triage kp-sage-triage kp_sage_triage
stamp_add_fpc kp-lynx-query kp-lynx-query kp_lynx_query
stamp_add_fpc kp-review kp-review kp_review
stamp_add_fpc kp-review-phased kp-review-phased kp_review_phased
stamp_add_fpc kp-review-clj-tier0 kp-review-clj-tier0 kp_review_clj_tier0
stamp_add_fpc kp-recon-export kp-recon-export kp_recon_export
stamp_add_fpc kp-recon-export-audience kp-recon-export-audience kp_recon_export_audience
stamp_add_fpc kp-code-review kp-code-review kp_code_review
stamp_add_fpc kp-code-review-pr-comment kp-code-review-pr-comment kp_code_review_pr_comment
stamp_add_fpc kp-validate kp-validate kp_validate

stamp_add kp-tui tui/kp-tui "$TUI_SOURCES"

{
  printf '{"commit":"%s","dirty":%s,"binaries":[' "$COMMIT" "$DIRTY"
  first=true
  for entry in "${STAMP_BIN_JSON[@]}"; do
    if $first; then first=false; else printf ','; fi
    printf '%s' "$entry"
  done
  printf ']}\n'
} >"$STAMP"

echo "build-native-bins: ok (includes tui/kp-tui; stamp $STAMP)"
