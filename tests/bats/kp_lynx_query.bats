#!/usr/bin/env bats

load test_helper

lynx_query_env_base() {
  export KP_LYNX_DB="${BATS_TEST_TMPDIR}/kp-lynx/kp.db"
  export KP_LYNX_SOURCE_DIR="${KP_FIXTURE_ROOT}/lynx-query/sources"
  mkdir -p "$KP_LYNX_SOURCE_DIR"
  printf 'fixture recon report\n' >"${KP_LYNX_SOURCE_DIR}/sample.md"
  rm -f "$KP_LYNX_DB"
}

lynx_query_run() {
  run --separate-stderr "$KP_BIN/kp-lynx-query" "$@"
}

@test "kp-lynx-query: sem --query rejeita com exit 2" {
  lynx_query_run
  [ "$status" -eq 2 ]
  [[ "${output}${stderr}" == *"--query é obrigatório"* ]]
}

@test "kp-lynx-query: pwsh/lynx indisponíveis retorna available:false sem quebrar" {
  lynx_query_env_base
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/missing-lynx"
  unset KP_LYNX_CRATE_ROOT

  lynx_query_run --query "CVE-2024-6387"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == false' >/dev/null
  echo "$output" | jq -e '.hits | length == 0' >/dev/null
  echo "$output" | jq -e '.reason | type == "string"' >/dev/null
}

@test "kp-lynx-query: stubs quati+lynx retornam available:true com hits" {
  lynx_query_env_base
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-stub"
  export KP_QUATI_INV_PS1="${KP_FIXTURE_ROOT}/lynx-query/quati-inv.ps1"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub"

  lynx_query_run --query "OpenSSH CVE" --top-k 3
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
  echo "$output" | jq -e '.hits[0].path == "fixture/report.md"' >/dev/null
  echo "$output" | jq -e '.hits[0].distance == 0.123' >/dev/null
}

@test "kp-lynx-query: DB existente pula reindex e consulta direto" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub"

  lynx_query_run --query "cached query"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
}

@test "kp-lynx-query: stderr diagnostics must not break JSON parse (#259)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-stderr-chatter"

  lynx_query_run --query "OpenSSH" --top-k 3
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
  echo "$output" | jq -e '.hits[0].path == "fixture/report.md"' >/dev/null
  echo "$output" | jq -e '(.hits[0].distance - 0.456 | fabs) < 0.001' >/dev/null
}

@test "kp-lynx-query: large stderr concurrent drain avoids pipe deadlock (#259)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-big-stderr"

  lynx_query_run --query "deadlock guard" --top-k 1
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
  echo "$output" | jq -e '.hits[0].path == "big/report.md"' >/dev/null
}

@test "kp-lynx-query: envelope real lê locator.path, excerpt e score (#363)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-fixture"
  export LYNX_STUB_JSON="${KP_FIXTURE_ROOT}/lynx-query/envelope-real.json"

  lynx_query_run --query "hello lynx sample" --top-k 3
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
  echo "$output" | jq -e '.hits[0].path == "a.txt"' >/dev/null
  echo "$output" | jq -e '.hits[0].path != "ignored-id"' >/dev/null
  echo "$output" | jq -e '.hits[0].excerpt == "hello lynx sample"' >/dev/null
  echo "$output" | jq -e '(.hits[0].distance - 0.25 | fabs) < 0.001' >/dev/null
  echo "$output" | jq -e '(.hits[0].score - 0.8 | fabs) < 0.001' >/dev/null
}

@test "kp-lynx-query: envelope sem locator usa id (#363)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-fixture"
  export LYNX_STUB_JSON="${KP_FIXTURE_ROOT}/lynx-query/envelope-id-only.json"

  lynx_query_run --query "id fallback"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == true' >/dev/null
  echo "$output" | jq -e '.hits[0].path == "from-id.md"' >/dev/null
}

@test "kp-lynx-query: contract_version desconhecida é erro claro (#363)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-fixture"
  export LYNX_STUB_JSON="${KP_FIXTURE_ROOT}/lynx-query/envelope-bad-version.json"

  lynx_query_run --query "bad version"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == false' >/dev/null
  echo "$output" | jq -e '.reason | contains("contract_version")' >/dev/null
  echo "$output" | jq -e '.reason | contains("1.0.0")' >/dev/null
  echo "$output" | jq -e '.reason | contains("array JSON") | not' >/dev/null
}

@test "kp-lynx-query: kind diferente de lynx_query_hits é erro claro (#363)" {
  lynx_query_env_base
  mkdir -p "$(dirname "$KP_LYNX_DB")"
  : >"$KP_LYNX_DB"
  export KP_PWSH_BIN="${KP_STUB_PATH}/pwsh-fail"
  export KP_LYNX_BIN="${KP_STUB_PATH}/lynx-stub-fixture"
  export LYNX_STUB_JSON="${KP_FIXTURE_ROOT}/lynx-query/envelope-bad-kind.json"

  lynx_query_run --query "bad kind"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.available == false' >/dev/null
  echo "$output" | jq -e '.reason | contains("lynx_query_hits")' >/dev/null
  echo "$output" | jq -e '.reason | contains("not_lynx")' >/dev/null
}
