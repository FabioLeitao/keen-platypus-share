#!/usr/bin/env bash
# Live tmux smoke for Stage 5 sage recommendation wiring (issue #148).
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SESSION="${KP_TUI_LIVE_SESSION:-kp-tui-148-live}"
BIN="$ROOT/tui/kp-tui"

echo "[tui-stage5-sage-live] building kp-tui..."
(
  cd "$ROOT/tui"
  go build -o "$BIN" .
)

echo "[tui-stage5-sage-live] hermetic kp-sage-triage sanity (embedded, sem Sage real)..."
sample='{"target":"lab.example.com","level":"error","cve_id":"CVE-2024-6387","message":"fixture"}'
out="$(printf '%s' "$sample" | "$ROOT/bin/kp-sage-triage")"
echo "$out" | jq -e '.triage_source == "embedded"' >/dev/null

if command -v tmux >/dev/null 2>&1; then
  tmux kill-session -t "$SESSION" 2>/dev/null || true
  tmux new-session -d -s "$SESSION" -c "$ROOT" \
    "export KP_BIN='$ROOT/bin'; exec '$BIN'"
  sleep 1
  echo "[tui-stage5-sage-live] tmux session: $SESSION (attach: tmux attach -t $SESSION)"
  echo "[tui-stage5-sage-live] capture inicial:"
  tmux capture-pane -p -t "$SESSION" | tail -15
  echo "[tui-stage5-sage-live] operador: Enter na missão → alvo → aguarde recon → → até deep-test; ver linha 'recomendação de escalação'"
else
  echo "[tui-stage5-sage-live] tmux ausente — build + kp-sage-triage OK; rode kp-tui manualmente" >&2
fi

echo "[tui-stage5-sage-live] OK"
