#!/usr/bin/env bats
# Control fixture for tests/bats/kp_tmp_hygiene.bats (#463): leaks names that are
# not kp-* on purpose (a dir, a file and a dotfile). It lives outside tests/bats,
# so the suite never runs it directly.

@test "leaks entries of any name in BATS_TMPDIR on purpose" {
  mkdir -p "${BATS_TMPDIR}/plain-leak-dir"
  : >"${BATS_TMPDIR}/plain-leak-file"
  : >"${BATS_TMPDIR}/.dot-leak"
}
