#!/usr/bin/env bash
# Operator-only helper: runs the opt-in Go corpus test (no network, not part of check-all).
# Product logic lives in go/kp-inventory/corpus_test.go — this script only documents env and invokes go test.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cat <<'EOF'
kp-inventory public corpus (operator-only, never CI)

1. Clone seven public repositories (one per stack) into subdirectories of one parent:
     go/ python/ node/ java/ rust/ iac/ clj/
   For clj/, #442 names penpot/penpot (deps.edn, shadow-cljs.edn).
   Upstreams are your choice; see corpus_test.go for expected signal checks.

2. Export:
     export KP_INVENTORY_CORPUS_DIR=/path/to/parent
     export KP_INVENTORY_PUBLIC_CORPUS=1

3. Run the guarded Go test (read-only inventory on each clone; skips missing dirs):
EOF
echo "     cd \"$ROOT/go/kp-inventory\" && go test -count=1 -run TestInventoryPublicCorpus ./..."
echo
cd "$ROOT/go/kp-inventory"
exec env KP_INVENTORY_PUBLIC_CORPUS="${KP_INVENTORY_PUBLIC_CORPUS:-1}" go test -count=1 -run TestInventoryPublicCorpus ./...
