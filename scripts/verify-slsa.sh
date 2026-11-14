#!/usr/bin/env bash
# Verify in-toto/SLSA subject digests against SBOM, local-provenance, and native bins.
# Default: missing bundle is OK (dev). --require is fail-closed on mapped subjects.
# --require-binaries requires the full GO/Rust/FPC inventory from kp_sbom_cdx.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 "$ROOT/scripts/lib/kp_slsa.py" verify "$@"
