#!/usr/bin/env bats

load test_helper

@test "regression shell-shadow #2: explicit bin path runs real kp-vuln-scan" {
  kp-vuln-scan() { :; }
  export KP_VULN_SCAN_NIKTO_TIMEOUT=1
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-ports-sample.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"=== kp-vuln-scan"* ]]
  [[ "$output" == *"porta 80"* ]]
}

@test "regression shell-shadow #2: bare function name would be empty (contrast)" {
  kp-vuln-scan() { :; }
  run kp-vuln-scan 127.0.0.1
  [ "$status" -eq 0 ]
  [[ "$output" != *"=== kp-vuln-scan"* ]]
}
