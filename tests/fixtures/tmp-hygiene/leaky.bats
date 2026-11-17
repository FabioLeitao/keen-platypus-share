#!/usr/bin/env bats
# Control fixture for tests/bats/kp_tmp_hygiene.bats (#461): leaks one kp-* dir on
# purpose. It lives outside tests/bats, so the suite never runs it directly.

@test "leaks a kp-* dir in BATS_TMPDIR on purpose" {
  mkdir -p "${BATS_TMPDIR}/kp-hygiene-leak-$$"
}
