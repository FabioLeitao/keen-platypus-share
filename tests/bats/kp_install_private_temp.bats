#!/usr/bin/env bats

load test_helper

# Host shells often export KP_HARNESS_CMD as an absolute zero-phased path (#533).
# ResolveHarnessExe accepts absolute paths, so --install-deps never runs curl.
setup() {
  kp_bats_common_setup
  export KP_INSTALL_SAVED_HARNESS_CMD="${KP_HARNESS_CMD:-}"
  unset KP_HARNESS_CMD
}

teardown() {
  if [[ -n "${KP_INSTALL_SAVED_HARNESS_CMD:-}" ]]; then
    export KP_HARNESS_CMD="$KP_INSTALL_SAVED_HARNESS_CMD"
  else
    unset KP_HARNESS_CMD
  fi
}

install_stub_path() {
  local stubdir="${BATS_TEST_TMPDIR}/kp-install-curl-stub"
  local out_log="${stubdir}/curl-out.log"
  local dir_log="${stubdir}/curl-dir.log"
  mkdir -p "$stubdir"
  : >"$out_log"
  : >"$dir_log"
  cat >"$stubdir/curl" <<EOF
#!/usr/bin/env bash
set -euo pipefail
out=""
while [[ \$# -gt 0 ]]; do
  if [[ "\$1" == "--output" ]]; then
    out="\$2"
    shift 2
    continue
  fi
  shift
done
[[ -n "\$out" ]]
printf '%s\n' "\$out" >>"$out_log"
parent=\${out%/*}
if [[ -x /usr/bin/stat ]]; then /usr/bin/stat -c '%a %u' "\$parent" >>"$dir_log"; fi
printf '#!/bin/sh\n' >"\$out"
printf 'exit 0\n' >>"\$out"
if [[ -x /bin/chmod ]]; then /bin/chmod 700 "\$out"; fi
exit 0
EOF
  chmod +x "$stubdir/curl"
  export KP_TEST_INSTALL_OUT_LOG="$out_log"
  export KP_TEST_INSTALL_DIR_LOG="$dir_log"
  echo "$stubdir"
}

@test "kp-harness-setup --install-deps uses private dir for zero-user-script curl output (#277)" {
  export HOME="${BATS_TEST_TMPDIR}/kp-install-home"
  mkdir -p "$HOME/.local/bin"
  local stubdir
  stubdir="$(install_stub_path)"
  PATH="${stubdir}:/usr/bin:/bin:${KP_BIN}" kp_run "$KP_ROOT/fpc/kp-harness-setup/kp_harness_setup" --install-deps --yes
  [[ "$output$stderr" == *"kp-install: ok zero"* ]]
  local script_path
  script_path="$(head -n1 "${stubdir}/curl-out.log")"
  [[ "$script_path" == *"/kp-install."* ]]
  [[ "$script_path" == */install.sh ]]
  [[ "$script_path" != "${TMPDIR:-/tmp}/kp-zero-install.sh" ]]
  local parent
  parent="$(dirname "$script_path")"
  [ ! -e "$parent" ]
  local mode_line
  mode_line="$(head -n1 "${stubdir}/curl-dir.log")"
  [[ "$mode_line" == 700\ * ]]
}

@test "kp-install zero-user-script does not follow symlink at legacy temp path (#277)" {
  export HOME="${BATS_TEST_TMPDIR}/kp-install-home-symlink"
  mkdir -p "$HOME/.local/bin"
  local tmp="${BATS_TEST_TMPDIR}/kp-install-tmp"
  local victim="${BATS_TEST_TMPDIR}/kp-install-victim.txt"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  printf 'unchanged\n' >"$victim"
  ln -s "$victim" "$tmp/kp-zero-install.sh"
  local stubdir
  stubdir="$(install_stub_path)"
  TMPDIR="$tmp" TMP="$tmp" TEMP="$tmp" PATH="${stubdir}:/usr/bin:/bin:${KP_BIN}" kp_run "$KP_ROOT/fpc/kp-harness-setup/kp_harness_setup" --install-deps --yes
  [[ "$(cat "$victim")" == 'unchanged' ]]
}
