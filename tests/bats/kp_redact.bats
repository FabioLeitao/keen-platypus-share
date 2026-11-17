#!/usr/bin/env bats

load test_helper

@test "regression #47: kp-redact preserves piped stdin (non-empty output)" {
  local out
  out="$(printf 'visible line\n' | "$KP_BIN/kp-redact")"
  [[ -n "$out" ]]
  [[ "$out" == *"visible line"* ]]
}

@test "regression #47: kp-redact redacts stripe sk_live_ underscore prefix" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/stripe_sk_live_underscore.in")"
  [[ "$out" == *"[REDACTED:token]"* ]]
  [[ "$out" != *"sk_live_abc123"* ]]
}

@test "regression #47: kp-redact redacts JSON-quoted password values" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/json_quoted_password.in")"
  [[ "$out" == *"[REDACTED:secret]"* ]]
  [[ "$out" != *"super_secret_value_12345"* ]]
}

@test "regression #47: kp-redact redacts nikto uncommon-header echo values" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/nikto_header_echo.in")"
  [[ "$out" == *"[REDACTED:nikto-echo]"* ]]
  [[ "$out" != *"mysecretapikeyvalue12345"* ]]
}

@test "positive: kp-redact leaves normal banner content unchanged" {
  local in out
  in="$(cat "$KP_FIXTURE_ROOT/redact/clean_passthrough.in")"
  out="$("$KP_BIN/kp-redact" <<< "$in")"
  [[ "$out" == "$in" ]]
}

@test "#177: kp-redact redacts Authorization header" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/auth_header.in")"
  [[ "$out" == *"[REDACTED:auth]"* ]]
  [[ "$out" != *"super-secret-bearer-value"* ]]
}

@test "#177: kp-redact redacts cookie values and keeps flags" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/cookie_header.in")"
  [[ "$out" == *"sess=[REDACTED:cookie]"* ]]
  [[ "$out" == *"HttpOnly"* ]]
  [[ "$out" == *"Secure"* ]]
  [[ "$out" == *"Path=[REDACTED:cookie]"* ]]
  [[ "$out" != *"abc123session"* ]]
}

@test "#177: kp-redact redacts Bearer and Basic tokens" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/bearer_basic.in")"
  [[ "$out" == *"Bearer [REDACTED:auth]"* ]]
  [[ "$out" == *"Basic [REDACTED:auth]"* ]]
  [[ "$out" != *"eyJhbGciOiJIUzI1NiJ9"* ]]
  [[ "$out" != *"dXNlcjpwYXNz"* ]]
}

@test "#177: kp-redact redacts known prefixes (AKIA/ghp_/sk_live_)" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/known_prefix.in")"
  [[ "$out" == *"[REDACTED:token]"* ]]
  [[ "$out" != *"AKIAIOSFODNN7EXAMPLE"* ]]
  [[ "$out" != *"ghp_abcdefghijklmnopqrst"* ]]
}

@test "#177: kp-redact swallows PEM private-key block" {
  local out
  out="$("$KP_BIN/kp-redact" < "$KP_FIXTURE_ROOT/redact/pem_block.in")"
  [[ "$out" == *"[REDACTED:key-block]"* ]]
  [[ "$out" == *"after key"* ]]
  [[ "$out" != *"BEGIN"* ]]
  [[ "$out" != *"MIIE"* ]]
}

@test "#177: kp-redact closed downstream pipe is exit 0" {
  local infile rc
  infile="${BATS_TEST_TMPDIR}/redact-broken-pipe.in"
  seq 1 20000 | sed 's/^/visible line /' >"$infile"
  run bash -c "'$KP_BIN/kp-redact' <'$infile' | head -n 1; exit \${PIPESTATUS[0]}"
  [ "$status" -eq 0 ]
  [[ "$output" == *"visible line"* ]]
}
