#!/usr/bin/env bats

load test_helper

@test "kp-notify-signal empty message is exit 2" {
  kp_run "$KP_BIN/kp-notify-signal"
  [ "$status" -eq 2 ]
  [[ "$output" == *"mensagem vazia"* ]]
}

@test "kp-notify-signal missing number is exit 3" {
  KP_SIGNAL_RECIPIENTS="+5511" kp_run "$KP_BIN/kp-notify-signal" "hello"
  [ "$status" -eq 3 ]
  [[ "$output" == *"KP_SIGNAL_NUMBER"* ]]
}

@test "kp-notify-signal posts JSON to /v2/send when health is up" {
  local port=8766
  python3 - "$port" <<'PY' &
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port = int(sys.argv[1])
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        body = json.loads(self.rfile.read(n))
        assert body.get("message") == "[KP estágio 4] done"
        assert body.get("number") == "+5500"
        assert body.get("recipients") == ["+5511"]
        self.send_response(201)
        self.end_headers()
    def log_message(self, *args):
        pass
HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
  server_pid=$!
  sleep 0.2
  export KP_SIGNAL_API_URL="http://127.0.0.1:${port}"
  export KP_SIGNAL_NUMBER="+5500"
  export KP_SIGNAL_RECIPIENTS="+5511"
  export KP_SIGNAL_TIMEOUT=5
  kp_run "$KP_BIN/kp-notify-signal" --stage 4 "done"
  status=$status
  kill "$server_pid" 2>/dev/null || true
  wait "$server_pid" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [[ "$output" == *"entregue via"* ]]
}
