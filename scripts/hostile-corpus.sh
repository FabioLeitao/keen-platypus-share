#!/bin/sh
# One command for the hostile corpus. No network. The cases are built in a
# temp dir inside the test, not in the worktree.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
cd "$root/go/kphostilecorpus"
exec go test -count=1 .
