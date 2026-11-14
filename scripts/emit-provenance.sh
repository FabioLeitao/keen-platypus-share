#!/usr/bin/env bash
# Local provenance JSON (commit/version/toolchain/digests). Not a signed attestation.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 "$ROOT/scripts/lib/kp_provenance.py" emit
