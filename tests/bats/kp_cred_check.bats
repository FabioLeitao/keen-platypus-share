#!/usr/bin/env bats

load test_helper

@test "kp-cred-check: com confirmacao envia exatamente um POST (stub curl)" {
  reset_stub_logs
  kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 0 ]
  grep -q 'POST_URL:http://lab.example.com/login' "$KP_CURL_STUB_LOG"
  grep -q 'POST_FIELD:username=testuser' "$KP_CURL_STUB_LOG"
  grep -q 'POST_FIELD:password=\[REDACTED\]' "$KP_CURL_STUB_LOG"
  [ "$(grep -c '^POST_URL:' "$KP_CURL_STUB_LOG")" -eq 1 ]
}

@test "kp-cred-check: sem confirmacao faz preview e nao chama POST" {
  reset_stub_logs
  run bash -c '"$1" --target lab.example.com --path /login --user testuser --password S3cretPass --allow-http 2>&1' \
    bash "$KP_BIN/kp-cred-check"
  [ "$status" -eq 1 ]
  [[ "$output" == *"PREVIEW"* ]]
  [[ "$output" == *"nenhuma requisição foi enviada"* ]]
  ! grep -q '^POST_URL:' "$KP_CURL_STUB_LOG" 2>/dev/null || false
  ! [[ "$output" == *"S3cretPass"* ]]
  [[ "$output" == *"S***s (10 caracteres)"* ]]
}

@test "kp-cred-check: KP_CRED_CHECK_CONFIRM=1 equivale a --confirmo-teste-unico" {
  reset_stub_logs
  KP_CRED_CHECK_CONFIRM=1 kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --allow-http
  [ "$status" -eq 0 ]
  [ "$(grep -c '^POST_URL:' "$KP_CURL_STUB_LOG")" -eq 1 ]
}

@test "kp-cred-check: rejeita virgula em --user (wordlist)" {
  reset_stub_logs
  run bash -c '"$1" --target lab.example.com --path /login --user u1,u2 --password p --confirmo-teste-unico 2>&1' \
    bash "$KP_BIN/kp-cred-check"
  [ "$status" -eq 1 ]
  [[ "$output" == *"REJEITADO"* ]]
  [[ "$output" == *"vírgula"* ]]
  ! grep -q '^POST_URL:' "$KP_CURL_STUB_LOG" 2>/dev/null || false
}

@test "kp-cred-check: linha AUDIT usa password_digest sem senha em claro" {
  reset_stub_logs
  kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 0 ]
  [[ "$output" == *"AUDIT:"* ]]
  [[ "$output" == *"password_digest="* ]]
  ! [[ "$output" =~ AUDIT:[^$'\n']*S3cretPass ]]
}

@test "kp-cred-check: HTTP 429 do stub vira rate_limited exit 4" {
  reset_stub_logs
  KP_CURL_STUB_HTTP_CODE=429 kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 4 ]
  [[ "$output" == *"http_code=429"* ]]
  [[ "$output" == *"result=rate_limited"* ]]
  [[ "$output" == *"rate_limit=true"* ]]
}

@test "kp-cred-check: HTTP 200 do stub aparece na linha AUDIT" {
  reset_stub_logs
  KP_CURL_STUB_HTTP_CODE=200 kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 0 ]
  [[ "$output" == *"http_code=200"* ]]
  [[ "$output" == *"result=login_success"* ]]
}

@test "kp-cred-check: lockout no corpo (sem 429) tambem da exit 4" {
  reset_stub_logs
  KP_CURL_STUB_HTTP_CODE=401 KP_CURL_STUB_BODY='too many attempts, try later' kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 4 ]
  [[ "$output" == *"result=rate_limited"* ]]
  [[ "$output" == *"http_code=401"* ]]
}

@test "kp-cred-check: curl real nunca usa -L (fonte + log stub)" {
  reset_stub_logs
  ! grep -E '"-L"|"--location"' "$KP_ROOT/go/kp-cred-check"/*.go
  kp_run "$KP_BIN/kp-cred-check" \
    --target lab.example.com \
    --path /login \
    --user testuser \
    --password 'S3cretPass' \
    --confirmo-teste-unico \
    --allow-http
  [ "$status" -eq 0 ]
  grep -q '^CMD: curl ' "$KP_CURL_STUB_LOG"
  ! grep -Eq ' -L([[:space:]]|$)' "$KP_CURL_STUB_LOG"
}
