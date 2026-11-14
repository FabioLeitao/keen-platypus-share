#!/usr/bin/env bash
# Stamp of a HEAD that already passed check-all on a clean tree.
# The file lives under .git/ and is never committed.
# check-all deletes it at the start of every run and writes it only after a
# green run with no skipped gate and an empty git status.

clear_pre_push_stamp() {
  local f
  f="$(git rev-parse --git-path kp-pre-push-ok 2>/dev/null)" || return 0
  rm -f "$f"
}

# $1 is "full" when every requested gate ran, "skipped" when a gate was omitted.
# A dirty tree does not get a stamp.
write_pre_push_stamp() {
  local mode="${1:-skipped}" f
  [[ "$mode" == "full" ]] || return 0
  [[ -z "$(git status --porcelain)" ]] || return 0
  f="$(git rev-parse --git-path kp-pre-push-ok)"
  printf '%s\n' "$(git rev-parse HEAD)" >"$f"
}
