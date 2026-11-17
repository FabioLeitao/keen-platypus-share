#!/usr/bin/env bats

load test_helper

setup_tshark_stubs() {
  unset KP_VULN_SCAN_TSHARK
  export KP_TSHARK_STUB_LOG="${BATS_TEST_TMPDIR}/kp-tshark-stub.log"
  : >"$KP_TSHARK_STUB_LOG"
  export KP_VULN_SCAN_TLS_TIMEOUT=5
  export KP_VULN_SCAN_NIKTO_TIMEOUT=1
  export KP_VULN_SCAN_CURL_TIMEOUT=2
  export KP_VULN_SCAN_WHATWEB_TIMEOUT=1
  export KP_VULN_SCAN_PANEL_TIMEOUT=1
  export KP_VULN_SCAN_TSHARK_CAPTURE_SEC=1
  export KP_TESTSSL_STUB_CIPHER="TLS_AES_256_GCM_SHA384"
  export KP_TESTSSL_STUB_CN="localhost"
  export KP_TSHARK_STUB_CIPHER="TLS_AES_256_GCM_SHA384"
  export KP_TSHARK_STUB_CN="localhost"
}

@test "default path never invokes tshark stub" {
  setup_tshark_stubs
  unset KP_VULN_SCAN_TSHARK
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt"
  [ "$status" -eq 0 ]
  [[ "$output" != *"[TLS tshark verify"* ]]
  [[ ! -s "$KP_TSHARK_STUB_LOG" ]]
}

@test "opt-in env invokes tshark and reports cipher MATCH" {
  setup_tshark_stubs
  export KP_VULN_SCAN_TSHARK=1
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt"
  [ "$status" -eq 0 ]
  [[ -s "$KP_TSHARK_STUB_LOG" ]]
  [[ "$output" == *"[TLS tshark verify"* ]]
  [[ "$output" == *"cipher: MATCH"* ]]
}

@test "opt-in flag --tshark-tls-verify reports cipher MATCH" {
  setup_tshark_stubs
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cipher: MATCH"* ]]
}

@test "wire verify reports cipher MISMATCH when stub diverges" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_CIPHER="TLS_CHACHA20_POLY1305_SHA256"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cipher: MISMATCH"* ]]
}

@test "regression #94 (Bugbot): CN verdict never uses SAN/dNSName" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_CERT_DER_HEX_FILE="$KP_FIXTURE_ROOT/tls/leaf-with-san.der.hex"
  export KP_TESTSSL_STUB_CN="cn.example.com"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cert CN: MATCH"* ]]
  [[ "$output" != *"san.example.com"* ]]
}

@test "regression #94 (Bugbot): multiple pcap handshakes flag verdict as ambiguous" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_HELLO_COUNT=2
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"handshakes TLS no pcap"* ]]
  [[ "$output" == *"ambíguo"* ]]
}

@test "regression #95 (Bugbot round 2): ambiguous handshake never emits MATCH/MISMATCH verdict" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_HELLO_COUNT=2
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cipher: INCONCLUSIVE (ambíguo"* ]]
  [[ "$output" == *"cert CN: INCONCLUSIVE (ambíguo"* ]]
  [[ "$output" != *"cipher: MATCH"* ]]
  [[ "$output" != *"cipher: MISMATCH"* ]]
  [[ "$output" != *"cert CN: MATCH"* ]]
  [[ "$output" != *"cert CN: MISMATCH"* ]]
}

@test "regression #95 (Bugbot round 2/6): CN extraction requests only the first (leaf) certificate occurrence" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_CERT_DER_HEX_FILE="$KP_FIXTURE_ROOT/tls/leaf-with-distinct-issuer.der.hex"
  export KP_TESTSSL_STUB_CN="leaf.example.com"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cert CN: MATCH"* ]]
  [[ "$output" != *"Test Root CA"* ]]
  grep -q 'occurrence=f' "$KP_TSHARK_STUB_LOG"
}

@test "regression #95 (Bugbot round 3): zero ServerHello in pcap never emits MATCH/MISMATCH verdict" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_HELLO_COUNT=0
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"nenhum ServerHello TLS completo"* ]]
  [[ "$output" == *"cipher: INCONCLUSIVE (nenhum handshake completo"* ]]
  [[ "$output" == *"cert CN: INCONCLUSIVE (nenhum handshake completo"* ]]
  [[ "$output" != *"cipher: MATCH"* ]]
  [[ "$output" != *"cipher: MISMATCH"* ]]
  [[ "$output" != *"cert CN: MATCH"* ]]
  [[ "$output" != *"cert CN: MISMATCH"* ]]
}

@test "regression #95 (Bugbot round 4): cipher fallback never picks ClientHello offer over ServerHello negotiated suite" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_CIPHER_FIELDS_EMPTY=1
  export KP_TSHARK_STUB_CLIENTHELLO_CIPHER="TLS_CHACHA20_POLY1305_SHA256"
  export KP_TESTSSL_STUB_CIPHER="TLS_AES_256_GCM_SHA384"
  export KP_TSHARK_STUB_CIPHER="TLS_AES_256_GCM_SHA384"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cipher: MATCH"* ]]
  [[ "$output" != *"CHACHA20"* ]]
}

@test "regression #95 (Bugbot round 5): CN extraction uses subject, never issuer, of a CA-signed leaf" {
  setup_tshark_stubs
  export KP_TSHARK_STUB_CERT_DER_HEX_FILE="$KP_FIXTURE_ROOT/tls/leaf-with-distinct-issuer.der.hex"
  export KP_TESTSSL_STUB_CN="leaf.example.com"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cert CN: MATCH"* ]]
  [[ "$output" != *"Test Root CA"* ]]
}

@test "regression #95 (Bugbot round 6): CN comparison is INCONCLUSIVE, never fabricated, when DER extraction is unavailable" {
  setup_tshark_stubs
  # KP_TSHARK_STUB_CERT_DER_HEX_FILE unset on purpose: no DER cert available,
  # so extract_pcap_cert_cn must fail cleanly rather than fall back to the
  # ambiguous "Common Name:" text-dump heuristic removed in round 6.
  export KP_TESTSSL_STUB_CN="localhost"
  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$KP_FIXTURE_ROOT/nmap/open-port-80-only.txt" \
    --tshark-tls-verify
  [ "$status" -eq 0 ]
  [[ "$output" == *"cert CN: INCONCLUSIVE"* ]]
  [[ "$output" != *"cert CN: MATCH"* ]]
  [[ "$output" != *"cert CN: MISMATCH"* ]]
}

tshark_capture_usable() {
  local probe err
  command -v tshark >/dev/null 2>&1 || return 1
  [[ "$(command -v tshark)" == "$KP_STUB_PATH/tshark" ]] && return 1
  probe="$(mktemp --suffix=.pcap)"
  err="$(mktemp)"
  if timeout 3 tshark -i lo -f "tcp port 0" -w "$probe" -a duration:1 -q 2>"$err"; then
    rm -f "$probe" "$err"
    return 0
  fi
  rm -f "$probe" "$err"
  return 1
}

@test "e2e tshark TLS verify MATCH against local openssl s_server" {
  if ! command -v openssl >/dev/null 2>&1; then
    skip "openssl not installed"
  fi
  if ! tshark_capture_usable; then
    skip "tshark live capture unavailable (wireshark group / CAP_NET_RAW)"
  fi

  local cert_dir port nmap_out srv_pid real_path
  cert_dir="${BATS_TEST_TMPDIR}/kp-tls-e2e"
  mkdir -p "$cert_dir"
  openssl req -x509 -newkey rsa:2048 -keyout "$cert_dir/key.pem" -out "$cert_dir/cert.pem" \
    -days 1 -nodes -subj "/CN=kp-e2e-local" 2>/dev/null

  port="$(python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
)"

  openssl s_server -accept "$port" -cert "$cert_dir/cert.pem" -key "$cert_dir/key.pem" \
    -quiet -www </dev/null >/dev/null 2>&1 &
  srv_pid=$!
  sleep 0.8

  nmap_out="${BATS_TEST_TMPDIR}/nmap-tls-e2e.txt"
  cat >"$nmap_out" <<EOF
Nmap scan report for localhost (127.0.0.1)
PORT     STATE SERVICE
${port}/tcp open  ssl/http
EOF

  real_path="${PATH//${KP_STUB_PATH}:/}"
  real_path="${real_path//${KP_STUB_PATH}/}"
  export PATH="${KP_BIN}:${real_path}"
  export KP_VULN_SCAN_TLS_TIMEOUT=15
  export KP_VULN_SCAN_NIKTO_TIMEOUT=1
  export KP_VULN_SCAN_CURL_TIMEOUT=3
  export KP_VULN_SCAN_WHATWEB_TIMEOUT=1

  kp_run "$KP_BIN/kp-vuln-scan" 127.0.0.1 \
    --nmap-output "$nmap_out" \
    --tshark-tls-verify

  kill "$srv_pid" 2>/dev/null || true
  wait "$srv_pid" 2>/dev/null || true

  [ "$status" -eq 0 ]
  [[ "$output" == *"[TLS tshark verify"* ]]
  [[ "$output" == *"cipher: MATCH"* || "$output" == *"cipher: MATCH (substring)"* ]]
}
