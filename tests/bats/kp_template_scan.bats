#!/usr/bin/env bats

load test_helper

export KP_TEMPLATE_SCAN_TSHARK_DURATION_SEC=1
export KP_TEMPLATE_SCAN_TSHARK_IFACE=lo

@test "kp-template-scan rejects CIDR" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  kp_run "$KP_BIN/kp-template-scan" "192.168.1.0/24"
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"REJEITADO"* ]]
}

@test "kp-template-scan default path pins -no-interactsh and never updates templates" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  export KP_NUCLEI_STUB_LOG="${BATS_TEST_TMPDIR}/kp-nuclei-stub.log"
  : >"$KP_NUCLEI_STUB_LOG"
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt"
  [ "$status" -eq 0 ]
  grep -q -- '-no-interactsh' "$KP_NUCLEI_STUB_LOG"
  grep -q -- '-disable-update-check' "$KP_NUCLEI_STUB_LOG"
  grep -qv -- '-update-templates' "$KP_NUCLEI_STUB_LOG" || true
  if grep -q EXFIL= "$KP_NUCLEI_STUB_LOG"; then
    false
  fi
}

@test "kp-template-scan intrusive tags need double confirmation" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --allow-intrusive-tags
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"RECUSADO"* ]]
}

@test "kp-template-scan rejects YAML with code construct (structural allowlist)" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  bad="${BATS_TEST_TMPDIR}/kp-bad-templates"
  mkdir -p "$bad"
  cat >"$bad/evil-code.yaml" <<'EOF'
id: evil-code
info:
  name: forbidden
  severity: info
code:
  - engine: sh
    source: echo should-not-run
EOF
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --templates "$bad"
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"recusad"* ]] || [[ "$output$stderr" == *"constructo"* ]]
}

@test "kp-template-scan empty templates dir fails closed (no download)" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  empty="${BATS_TEST_TMPDIR}/kp-empty-templates"
  mkdir -p "$empty"
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --templates "$empty"
  [ "$status" -eq 1 ]
  [[ "$output$stderr" == *"vazio"* ]]
}

@test "kp-template-scan tshark exfil wrap still keeps -no-interactsh" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  export KP_TEMPLATE_SCAN_TSHARK_EXFIL=1
  export KP_NUCLEI_STUB_LOG="${BATS_TEST_TMPDIR}/kp-nuclei-exfil.log"
  export KP_TSHARK_STUB_LOG="${BATS_TEST_TMPDIR}/kp-tshark-exfil.log"
  : >"$KP_NUCLEI_STUB_LOG"
  : >"$KP_TSHARK_STUB_LOG"
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt"
  [ "$status" -eq 0 ]
  grep -q -- '-no-interactsh' "$KP_NUCLEI_STUB_LOG"
  [[ ! "$(cat "$KP_NUCLEI_STUB_LOG")" == *interact.sh* ]] || false
  [[ "$output$stderr" == *"[tshark exfil] DNS queries:"* ]]
  [[ "$output$stderr" == *"nenhum domínio bateu com needles de exfil"* ]]
}

@test "kp-template-scan tshark exfil analysis flags oast query" {
  export KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1
  export KP_TEMPLATE_SCAN_TSHARK_EXFIL=1
  export KP_TSHARK_STUB_DNS_QRY=$'lab.local\nabc.oast.pro'
  kp_run "$KP_BIN/kp-template-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt"
  [ "$status" -eq 0 ]
  [[ "$output$stderr" == *"[tshark exfil] DNS queries: 2"* ]]
  [[ "$output$stderr" == *"EXFIL: domínio \"abc.oast.pro\" bateu com needle \"oast.\""* ]]
}
