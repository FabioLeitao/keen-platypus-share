#!/usr/bin/env bash
# Operator ritual: host natives (Go + FPC + Rust) + tui/kp-tui — one entrypoint.
# From repo root: ./scripts/build-operator-native.sh
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="${HOME}/.cargo/bin:${HOME}/.local/bin:${HOME}/bin:/usr/bin:/bin"
cd "$ROOT"
./scripts/build-native-bins.sh "$@"
echo "build-operator-native: KP_BIN=${ROOT}/bin  TUI=${ROOT}/tui/kp-tui"
echo "  live smoke (dedicated tmux, not operator author pane): ./scripts/tui-stage5-sage-live.sh"
