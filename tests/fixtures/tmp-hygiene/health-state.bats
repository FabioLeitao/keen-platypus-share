#!/usr/bin/env bats
# Control fixture for tests/bats/kp_tmp_hygiene.bats (#463): loads the real
# test_helper, whose setup recreates kp-health-state in BATS_TMPDIR, the one
# tolerated name. The tests write what kp-health --mark writes there.

load ../../bats/test_helper

@test "writes the health state file, first time" {
  : >"${KP_HEALTH_STATE_DIR}/last-scan-ok"
}

@test "writes the health state file again at the same path" {
  : >"${KP_HEALTH_STATE_DIR}/last-scan-ok"
}
