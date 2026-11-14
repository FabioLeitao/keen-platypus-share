#!/usr/bin/env bash
# Live tmux smoke for Stage 5 Lynx retrieval wiring (issue #151).
# Hermetic: força kp-lynx-query available:false — nunca Quati/Lynx real em teste UI.
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SESSION="${KP_TUI_LIVE_SESSION:-kp-tui-151-live}"
BIN="$ROOT/tui/kp-tui"
STUB="$ROOT/tests/fixtures/bin-stubs/pwsh-fail"

echo "[tui-stage5-lynx-live] building kp-tui..."
(
  cd "$ROOT/tui"
  go build -o "$BIN" .
)

echo "[tui-stage5-lynx-live] hermetic kp-lynx-query sanity (available:false)..."
export KP_PWSH_BIN="$STUB"
export KP_LYNX_DB="${BATS_TMPDIR:-/tmp}/kp-lynx-live-empty/kp.db"
rm -rf "$(dirname "$KP_LYNX_DB")"
out="$("$ROOT/bin/kp-lynx-query" --query "CVE-2024-6387 openssh" --top-k 3)"
echo "$out" | jq -e '.available == false' >/dev/null
echo "$out" | jq -e '.hits | length == 0' >/dev/null

if command -v tmux >/dev/null 2>&1; then
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  tmux new-session -d -s "$SESSION" -c "$ROOT" \
    "export KP_BIN='$ROOT/bin'; export KP_PWSH_BIN='$STUB'; export KP_LYNX_DB='$KP_LYNX_DB'; exec '$BIN'"
  sleep 1
  echo "[tui-stage5-lynx-live] tmux session: $SESSION (attach: tmux attach -t $SESSION)"
  echo "[tui-stage5-lynx-live] capture inicial:"
  tmux capture-pane -p -t "$SESSION" | tail -15
  echo "[tui-stage5-lynx-live] operador: Enter na missão → alvo → aguarde recon → → até deep-test;"
  echo "[tui-stage5-lynx-live] esperado: bloco Sage (sem recomendação) e SEM bloco Lynx (available:false)"
else
  echo "[tui-stage5-lynx-live] tmux ausente — build + kp-lynx-query OK; rode kp-tui manualmente" >&2
fi

echo "[tui-stage5-lynx-live] OK"
