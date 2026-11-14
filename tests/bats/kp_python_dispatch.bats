#!/usr/bin/env bats

load test_helper

@test "cutover bins are python dispatchers not bash" {
  for t in kp-recon kp-notify-webhook kp-notify-signal kp-otel kp-harness-setup kp-health zero-review kp-layer-a kp-stage45 kp-layer-c kp-redact kp-passive-recon kp-deep-test kp-sage-triage kp-lynx-query kp-review kp-review-clj-tier0 kp-review-phased kp-issue-triage kp-recon-export kp-recon-export-audience kp-code-review kp-code-review-pr-comment kp-cred-check kp-publish kp-validate kp-validate-phased kp-vuln-scan kp-template-scan kp-cve-lookup; do
    head -n1 "$KP_BIN/$t" | grep -q python
  done
}

@test "kp-health --help via python dispatcher" {
  kp_run "$KP_BIN/kp-health" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"uso: kp-health"* ]]
}

@test "kp-passive-recon --help via python dispatcher" {
  kp_run "$KP_BIN/kp-passive-recon" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"uso: kp-passive-recon"* ]]
}
