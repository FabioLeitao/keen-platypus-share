#!/usr/bin/env bash
# Install tracked git hooks via core.hooksPath (issue #84 fase 2).
# Idempotent: safe on fresh clone or repeated runs.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

for hook in pre-commit pre-push; do
  if [[ ! -f ".githooks/${hook}" ]]; then
    echo "install-hooks: faltando .githooks/${hook}" >&2
    exit 1
  fi
  chmod +x ".githooks/${hook}"
done

git config core.hooksPath .githooks

echo "install-hooks: core.hooksPath=.githooks (idempotente)"
echo "  pre-commit → staged shellcheck, ruff, bandit, markdown/docs guards, plans/man when touched"
echo "  pre-push   → ./scripts/check-all.sh --fast (bloqueia push se falhar)"
echo ""
echo "Rode './scripts/check-all.sh' (ou --fast) manualmente antes do PR quando fizer sentido;"
echo "os hooks são rede de segurança, não substituto de revisão consciente."
