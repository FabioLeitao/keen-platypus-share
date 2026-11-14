#!/usr/bin/env bash
# Paths that must be attached to a GitHub Release (issue #198). Wrapper only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
exec python3 "$ROOT/scripts/lib/kp_slsa.py" release-upload-paths "$@"
