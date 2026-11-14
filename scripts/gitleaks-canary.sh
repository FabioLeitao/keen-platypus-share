#!/usr/bin/env bash
# Plant a synthetic secret in a temp repo and run pinned gitleaks 8.30.1
# with this repo's config. Exit 1 when the secret is not found.
# shellcheck shell=bash
set -euo pipefail

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
if [[ -n "${KP_GITLEAKS_BIN:-}" ]]; then
  bin=$KP_GITLEAKS_BIN
else
  # shellcheck source=scripts/lib/kp-tool-bootstrap.sh
  source "$root/scripts/lib/kp-tool-bootstrap.sh"
  kp_ensure_gitleaks
  bin=$(command -v gitleaks)
fi
ver=$("$bin" version 2>/dev/null || true)
if [[ "$ver" != *8.30.1* ]]; then
  echo "gitleaks-canary: expected pinned 8.30.1, got: ${ver}" >&2
  exit 1
fi

config=${KP_GITLEAKS_CANARY_CONFIG:-$root/.gitleaks.toml}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git -C "$work" init -q
# ghp_ is what the pinned github-pat rule flags. The AWS example key is ignored
# because its suffix is EXAMPLE, so scenario A would pass with no config.
tok="ghp_$(head -c 400 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9' | head -c 36)"
printf 'token = "%s"\n' "$tok" >"$work/secret.txt"
git -C "$work" add secret.txt
git -C "$work" \
  -c user.email=canary@example.invalid \
  -c user.name=canary \
  -c commit.gpgsign=false \
  commit -qm canary

scan() {
  local cfg=$1
  local rc=0
  if [[ -n "$cfg" ]]; then
    "$bin" git --no-banner --redact --exit-code 2 --config "$cfg" "$work" >/dev/null 2>&1 || rc=$?
  else
    "$bin" git --no-banner --redact --exit-code 2 "$work" >/dev/null 2>&1 || rc=$?
  fi
  printf '%s' "$rc"
}

# A leak is exit 2 (--exit-code 2). Exit 0 is a clean scan. Exit 1 is also a
# config that failed to load, so it is not a detection.
a=$(scan "")
if [[ "$a" -ne 2 ]]; then
  echo "gitleaks-canary: A missed the secret with no config" >&2
  exit 1
fi

# B: this repo's config. Dropping [extend] is not exit 2, and this script fails.
b=$(scan "$config")
if [[ "$b" -ne 2 ]]; then
  echo "gitleaks-canary: B missed the secret with ${config}" >&2
  exit 1
fi
