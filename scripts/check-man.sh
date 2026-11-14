#!/usr/bin/env bash
# Validate man pages (issue #199). Prefer groff -mandoc; fall back to man -l.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
python3 scripts/render-kp-man.py
if ! git diff --quiet -- docs/man; then
  echo "check-man: generated pages differ from the committed ones; run scripts/render-kp-man.py and commit" >&2
  git diff --stat -- docs/man >&2 || true
  exit 1
fi
python3 - <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, "scripts/lib")
from kp_cli_surface import PYPROJECT_SCRIPTS, assert_catalog_complete
assert_catalog_complete()
man = Path("docs/man")
missing = [n for n in PYPROJECT_SCRIPTS if not (man / f"{n}.1").is_file()]
if missing:
    raise SystemExit(f"check-man: missing man1 {missing}")
if not (man / "kp-license.5").is_file():
    raise SystemExit("check-man: missing docs/man/kp-license.5")
if not (man / "kp.7").is_file():
    raise SystemExit("check-man: missing docs/man/kp.7")
text = (man / "kp.7").read_text(encoding="utf-8")
if "KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL" not in text:
    raise SystemExit("check-man: kp.7 dropped KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL")
print("check-man: catalog files present")
PY

lint() {
  local f="$1"
  if command -v groff >/dev/null 2>&1; then
    groff -mandoc -Tutf8 -z "$f"
  elif command -v mandoc >/dev/null 2>&1; then
    mandoc -T lint "$f"
  else
    man --warnings -l "$f" >/dev/null
  fi
}

shopt -s nullglob
for f in docs/man/*.1 docs/man/*.5 docs/man/*.7; do
  lint "$f" || {
    echo "check-man: lint failed: $f" >&2
    exit 1
  }
done
bash -n contrib/bash-completion/keen-platypus
echo "check-man: groff/man + bash -n ok"
