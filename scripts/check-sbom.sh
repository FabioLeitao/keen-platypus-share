#!/usr/bin/env bash
# Verify committed dual CycloneDX vs regenerate; live hashes when binaries exist.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 "$ROOT/scripts/lib/kp_sbom_cdx.py" --check
