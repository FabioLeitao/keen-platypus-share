# Shared FPC flags. Release compiles always pass -B so a unit built with
# -dKP_LICENSE_TEST_OVERRIDE cannot be reused.
# shellcheck shell=bash
kp_fpc_base_flags() {
  # Set for the caller. Sourced, not used in this file.
  # shellcheck disable=SC2034
  KP_FPC_BASE_FLAGS=(-Mobjfpc -Scghi -O1 -B)
}
