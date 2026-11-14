#!/usr/bin/env bats

load test_helper

NVD_PID=""

teardown() {
  if [[ -n "${NVD_PID:-}" ]]; then
    kill "$NVD_PID" 2>/dev/null || true
    wait "$NVD_PID" 2>/dev/null || true
    NVD_PID=""
  fi
}

start_nvd_stub() {
  local port="$1"
  python3 - "$port" "$KP_FIXTURE_ROOT/nvd" <<'PY' &
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import urlparse, parse_qs

port = int(sys.argv[1])
fix = Path(sys.argv[2])
cpes = (fix / "cpes-openssh.json").read_bytes()
cves = (fix / "cves-openssh.json").read_bytes()
v2 = (fix / "cves-v2.json").read_bytes()

class H(BaseHTTPRequestHandler):
    def do_GET(self):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        if u.path.endswith("/cpes/2.0") or "/cpes/" in u.path:
            body = cpes
        elif "keywordSearch" in q:
            body = v2
        else:
            body = cves
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
  NVD_PID=$!
  sleep 0.2
}

start_fail_stub() {
  local port="$1"
  python3 - "$port" <<'PY' &
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port = int(sys.argv[1])
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(503)
        self.end_headers()
    def log_message(self, *args):
        pass
HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
  NVD_PID=$!
  sleep 0.2
}

@test "kp-cve-lookup --help is usage exit 1" {
  kp_run "$KP_BIN/kp-cve-lookup" --help
  [ "$status" -eq 1 ]
  [[ "$output" == *"kp-cve-lookup --product"* ]]
}

@test "kp-cve-lookup --product OpenSSH prints HIGH CVE from stub NVD" {
  local port=18765
  start_nvd_stub "$port"
  export KP_CVE_LOOKUP_CVE_API="http://127.0.0.1:${port}/cves/2.0"
  export KP_CVE_LOOKUP_CPE_API="http://127.0.0.1:${port}/cpes/2.0"
  export KP_CVE_LOOKUP_SLEEP=0
  kp_run "$KP_BIN/kp-cve-lookup" --product OpenSSH --version 9.6p1
  [ "$status" -eq 0 ]
  [[ "$output" == *"CVE-2024-6387"* ]]
  [[ "$output" == *"[HIGH 8.1]"* ]]
  [[ "$output" == *"https://nvd.nist.gov/vuln/detail/CVE-2024-6387"* ]]
  [[ "$output" == *"outro(s) produto(s)"* ]]
}

@test "kp-cve-lookup query failure is not confirmed zero CVE" {
  local port=18766
  start_fail_stub "$port"
  export KP_CVE_LOOKUP_CVE_API="http://127.0.0.1:${port}/cves/2.0"
  export KP_CVE_LOOKUP_SLEEP=0
  export KP_CVE_LOOKUP_TIMEOUT=2
  kp_run "$KP_BIN/kp-cve-lookup" --cpe23 'cpe:2.3:a:openbsd:openssh:9.6:p1:*:*:*:*:*:*'
  [ "$status" -eq 3 ]
  [[ "$output" == *"NAO é \"zero CVE confirmado\""* ]]
  [[ "$output" == *"falha de consulta"* ]]
  [[ "$output" != *"nenhum CVE encontrado"* ]]
}

@test "kp-cve-lookup --keyword warns it is not version-filtered" {
  local port=18767
  start_nvd_stub "$port"
  export KP_CVE_LOOKUP_CVE_API="http://127.0.0.1:${port}/cves/2.0"
  export KP_CVE_LOOKUP_SLEEP=0
  kp_run "$KP_BIN/kp-cve-lookup" --keyword widget
  [ "$status" -eq 0 ]
  [[ "$output" == *"NÃO filtrado por versão"* ]]
}

@test "kp-cve-lookup --batch queries two lines against stub" {
  local port=18768
  start_nvd_stub "$port"
  export KP_CVE_LOOKUP_CVE_API="http://127.0.0.1:${port}/cves/2.0"
  export KP_CVE_LOOKUP_CPE_API="http://127.0.0.1:${port}/cpes/2.0"
  export KP_CVE_LOOKUP_SLEEP=0
  kp_run bash -c "printf 'OpenSSH|9.6p1\nnginx|1.31.4\n' | '$KP_BIN/kp-cve-lookup' --batch"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CVE-2024-6387"* ]]
}
