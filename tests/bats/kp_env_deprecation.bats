#!/usr/bin/env bats

load test_helper

@test "regression env-var #1: kp-recon honors KP_RECON_NMAP_TIMEOUT over slow stub" {
  export KP_TEST_STUB_SLEEP=10
  export KP_RECON_NMAP_TIMEOUT=1
  local start elapsed
  start=$SECONDS
  kp_run "$KP_BIN/kp-recon" 127.0.0.1
  elapsed=$((SECONDS - start))
  [ "$elapsed" -lt 5 ]
  [ "$status" -eq 0 ]
}

@test "regression env-var #1: kp-recon warns when KP_ZERO_RECON_NMAP_TIMEOUT is set" {
  export KP_ZERO_RECON_NMAP_TIMEOUT=1
  export KP_TEST_STUB_SLEEP=0
  kp_run "$KP_BIN/kp-recon" 127.0.0.1
  [ "$status" -eq 0 ]
  [[ "$output" == *"deprecated"* ]]
  [[ "$output" == *"KP_ZERO_RECON_NMAP_TIMEOUT"* ]]
}

@test "regression env-var #1: kp-vuln-scan warns on deprecated KP_ZERO_VULN_SCAN_CURL_TIMEOUT" {
  export KP_ZERO_VULN_SCAN_CURL_TIMEOUT=3
  export KP_VULN_SCAN_NIKTO_TIMEOUT=1
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-ports-sample.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"deprecated"* ]]
  [[ "$output" == *"KP_ZERO_VULN_SCAN_CURL_TIMEOUT"* ]]
}
