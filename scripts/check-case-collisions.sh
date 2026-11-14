#!/usr/bin/env bash
# Check tracked files for case-only collisions.
set -Eeuo pipefail

ROOT="${1:-.}"
if ! REPO_ROOT="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)"; then
  echo "check-case-collisions: not inside a git worktree: $ROOT" >&2
  exit 1
fi

python3 - "$REPO_ROOT" <<'PY'
from collections import defaultdict
from pathlib import Path
import subprocess
import sys

repo = Path(sys.argv[1])
raw = subprocess.check_output(
    ["git", "-C", str(repo), "ls-files", "-z", "--cached"],
)
paths = [p.decode("utf-8", "surrogateescape") for p in raw.split(b"\0") if p]
groups: dict[str, list[str]] = defaultdict(list)
for path in paths:
    groups[path.casefold()].append(path)

collisions = [sorted(paths, key=lambda item: item.casefold()) for paths in groups.values() if len(paths) > 1]
if collisions:
    print("check-case-collisions: tracked paths differ only by case:", file=sys.stderr)
    for group in sorted(
        collisions,
        key=lambda paths: [item.casefold() for item in paths],
    ):
        for item in group:
            print(f"  - {item}", file=sys.stderr)
        print(file=sys.stderr)
    raise SystemExit(1)

print("check-case-collisions: ok", file=sys.stderr)
PY
