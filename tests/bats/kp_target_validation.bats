#!/usr/bin/env bats

load test_helper

@test "kp-recon rejects CIDR target" {
  assert_rejects_target kp-recon "10.0.0.0/24"
}

@test "kp-recon rejects comma-separated target list" {
  assert_rejects_target kp-recon "127.0.0.1,127.0.0.2"
}

@test "kp-recon rejects wildcard in target" {
  assert_rejects_target kp-recon "10.0.0.*"
}

@test "kp-vuln-scan rejects CIDR target" {
  assert_rejects_target kp-vuln-scan "192.168.1.0/24"
}

@test "kp-vuln-scan rejects space-separated targets" {
  assert_rejects_target kp-vuln-scan "127.0.0.1 127.0.0.2"
}

@test "kp-vuln-scan rejects IP range notation" {
  assert_rejects_target kp-vuln-scan "10.0.0.1-10.0.0.50"
}
