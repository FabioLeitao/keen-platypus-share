#!/usr/bin/env bats

load test_helper

setup() {
  export KP_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export KP_BIN="${KP_ROOT}/bin"
  export KP_FIXTURE_ROOT="${KP_ROOT}/tests/fixtures"
  export KP_STUB_PATH="${BATS_TEST_TMPDIR}/kp-passive-stub"
  mkdir -p "$KP_STUB_PATH"
  export PATH="${KP_STUB_PATH}:${KP_BIN}:${PATH}"
}

@test "kp-passive-recon --help mentions fields not json and never-zero" {
  kp_run "$KP_BIN/kp-passive-recon" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"uso: kp-passive-recon"* ]]
  [[ "$output" == *"-T json"* ]]
  [[ "$output" == *"zero"* ]]
}

@test "kp-passive-recon without iface is usage failure" {
  kp_run "$KP_BIN/kp-passive-recon"
  [ "$status" -eq 2 ]
}

@test "kp-passive-recon rejects shell metacharacters in iface" {
  kp_run "$KP_BIN/kp-passive-recon" 'lo;id'
  [ "$status" -eq 2 ]
  [[ "$output" == *"iface inválida"* ]]
}

@test "kp-passive-recon uses tshark -T fields argv and succeeds on stub packets" {
  log="${BATS_TEST_TMPDIR}/tshark-argv.log"
  cat >"${KP_STUB_PATH}/tshark" <<EOF
#!/bin/sh
printf '%s\n' "\$@" >"$log"
printf '1\teth:ethertype:ip:udp:dns\t127.0.0.1\t127.0.0.1\n'
exit 0
EOF
  chmod +x "${KP_STUB_PATH}/tshark"
  unset KP_TSHARK_BIN || true
  kp_run "$KP_BIN/kp-passive-recon" lo 3
  [ "$status" -eq 0 ]
  [[ "$output" == *"127.0.0.1"* ]]
  grep -q -- '-T' "$log"
  grep -q -- 'fields' "$log"
  ! grep -q -- 'json' "$log"
  grep -q -- 'lo' "$log"
}

@test "kp-passive-recon loud-fails on 0 packets captured" {
  cat >"${KP_STUB_PATH}/tshark" <<'EOF'
#!/bin/sh
echo "0 packets captured"
exit 0
EOF
  chmod +x "${KP_STUB_PATH}/tshark"
  unset KP_TSHARK_BIN || true
  kp_run "$KP_BIN/kp-passive-recon" lo 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"0 packets captured"* ]]
  [[ "$output" == *"TROUBLESHOOTING.md"* ]]
}

@test "kp-passive-recon python shim is not bash" {
  head -n1 "$KP_BIN/kp-passive-recon" | grep -q python
}
