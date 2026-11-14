#!/usr/bin/env bash
# Dual CycloneDX (application + runtime executable set). No Syft, no GHAS.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 "$ROOT/scripts/lib/kp_sbom_cdx.py" --write
