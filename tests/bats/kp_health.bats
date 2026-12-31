#!/usr/bin/env bats

load test_helper

# Host shell often exports KP_HARNESS_CMD as an absolute zero-phased stub path (#533).
# That breaks substrate probes (providers list, --list-tools) and makes status != 0.
setup() {
  kp_bats_common_setup
  export KP_HEALTH_SAVED_HARNESS_CMD="${KP_HARNESS_CMD:-}"
  unset KP_HARNESS_CMD
}

teardown_case_harness() {
  if [[ -n "${KP_HEALTH_SAVED_HARNESS_CMD:-}" ]]; then
    export KP_HARNESS_CMD="$KP_HEALTH_SAVED_HARNESS_CMD"
  else
    unset KP_HARNESS_CMD
  fi
}

INFERENCE_SERVER_PID=""
INFERENCE_TEST_DIRS=()

teardown() {
  teardown_case_harness
  if [[ -n "${INFERENCE_SERVER_PID:-}" ]]; then
    kill "$INFERENCE_SERVER_PID" 2>/dev/null || true
    wait "$INFERENCE_SERVER_PID" 2>/dev/null || true
    INFERENCE_SERVER_PID=""
  fi
  local d
  for d in "${INFERENCE_TEST_DIRS[@]}"; do
    rm -rf "$d"
  done
  INFERENCE_TEST_DIRS=()
}

inference_register_temp_dir() {
  INFERENCE_TEST_DIRS+=("$1")
}

pick_free_port() {
  python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
}

# Substrate probes need real curl JSON bodies; the generic bin-stubs/curl is not enough.
health_real_curl_path() {
  local _p curl_bin curl_dir
  _p="${PATH}"
  curl_bin="$(PATH="/usr/local/bin:/usr/bin:/bin" command -v curl 2>/dev/null || true)"
  # bin-stubs/ stays on PATH for zero/ollama/gh; only curl is exposed before it,
  # otherwise the real /usr/bin/ollama shadows the ollama stub.
  curl_dir="${BATS_TEST_TMPDIR}/real-curl"
  mkdir -p "$curl_dir"
  ln -sf "${curl_bin:-/usr/bin/curl}" "${curl_dir}/curl"
  PATH="${KP_BIN}:${curl_dir}:${KP_STUB_PATH}:$(printf '%s' "$_p" | tr ':' '\n' | grep -Fv "${KP_STUB_PATH}" | paste -sd: -)"
  export PATH
}

health_skills_ok_env() {
  kp_bats_skills_lock_sync
}

start_inference_static_server() {
  local root="$1"
  if [[ -n "${INFERENCE_SERVER_PID:-}" ]]; then
    stop_inference_server "$INFERENCE_SERVER_PID"
  fi
  INFERENCE_SERVER_PORT="$(pick_free_port)"
  python3 -m http.server "$INFERENCE_SERVER_PORT" --bind 127.0.0.1 --directory "$root" >/dev/null 2>&1 &
  INFERENCE_SERVER_PID=$!
}

stop_inference_server() {
  local pid="$1"
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

@test "kp-health exit 0 when local HTTP listener responds" {
  local port server_pid
  health_skills_ok_env
  health_real_curl_path
  # Host ~/.local/share/zero/skills/skills.lock can be stale vs repo SKILL.md
  # (keen-platypus#101/#102). Isolate this liveness test from that substrato fail.
  export KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-http-$$.lock"
  port="$(pick_free_port)"
  python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1 &
  server_pid=$!
  sleep 0.3
  kp_run "$KP_BIN/kp-health" --target 127.0.0.1 --port "$port" --http
  kill "$server_pid" 2>/dev/null || true
  wait "$server_pid" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] tcp 127.0.0.1:${port}"* ]]
  [[ "$output" == *"[ok] http 127.0.0.1:${port}"* ]]
}

@test "kp-health exit non-zero when target port is closed" {
  local port
  port="$(pick_free_port)"
  kp_run "$KP_BIN/kp-health" --target 127.0.0.1 --port "$port" --http
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] tcp 127.0.0.1:${port}"* ]]
}

# keen-platypus#382: the skill-hash line moved to kp-doctor. kp-health must not print it.

@test "kp-health lists tier-0 CLJ Remora prerequisites as info when unset" {
  health_skills_ok_env
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"tier-0 (CLJ/Remora)"* ]]
  [[ "$output" == *"KP_SAGE_REMORA_DIR"* ]]
  [[ "$output" == *"[info]"* ]]
}

@test "kp-health does not print a skill line" {
  health_skills_ok_env
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-$$.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" != *"skill code-review"* ]]
  [[ "$output" != *"[info] skill"* ]]
  [[ "$output" != *"[ok] skill"* ]]
  [[ "$output" != *"[fail] skill"* ]]
}

@test "kp-health --json reports inference from a fixture without failing the toolchain" {
  local real_hash
  real_hash="sha256:$(sha256sum "${KP_ROOT}/skills/code-review/SKILL.md" | awk '{print $1}')"
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/skills-matching-hash.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  printf '{"code-review": {"source": "x", "hash": "%s"}}' "$real_hash" \
    >"$KP_HEALTH_ZERO_SKILLS_LOCK"
  cat >"${BATS_TEST_TMPDIR}/inference-up.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture-model","num_ctx_loaded":4096,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"hermetic fixture"}
EOF
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/inference-up.json"
  kp_run "$KP_BIN/kp-health" --json
  up_status="$status"
  [[ "$output" == *'"inference"'* ]]
  [[ "$output" == *'"model" : "fixture-model"'* ]]
  [[ "$output" == *'"num_ctx_loaded" : 4096'* ]]
  cat >"${BATS_TEST_TMPDIR}/inference-down.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":false,"model":null,"num_ctx_loaded":null,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"endpoint unreachable"}
EOF
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/inference-down.json"
  kp_run "$KP_BIN/kp-health" --json
  [ "$status" -eq "$up_status" ]
  [[ "$output" == *'"reachable" : false'* ]]
  [[ "$output" == *'"tool" : "kp-health"'* ]]
  [[ "$output" != *'"name" : "inference"'* ]]
}

@test "kp-health inference probes ollama /api/ps with model and num_ctx_loaded" {
  local port root baseline_status
  health_skills_ok_env
  kp_run "$KP_BIN/kp-health" --json
  baseline_status="$status"
  unset KP_INFERENCE_FIXTURE
  root="${BATS_TEST_TMPDIR}/inf-ollama-up"
  mkdir -p "${root}/api"
  inference_register_temp_dir "$root"
  printf '%s' '{"models":[{"name":"qwen2.5-coder:7b","num_ctx":8192}]}' >"${root}/api/ps"
  health_real_curl_path
  start_inference_static_server "$root"
  sleep 0.3
  export KP_OLLAMA_URL="http://127.0.0.1:${INFERENCE_SERVER_PORT}"
  export KP_OPENAI_BASE_URL=""
  export KP_INFERENCE_BACKEND="auto"
  kp_run "$KP_BIN/kp-health" --json
  [ "$status" -eq "$baseline_status" ]
  [[ "$output" == *'"backend" : "ollama"'* ]]
  [[ "$output" == *'"reachable" : true'* ]]
  [[ "$output" == *'"model" : "qwen2.5-coder:7b"'* ]]
  [[ "$output" == *'"num_ctx_loaded" : 8192'* ]]
}

@test "kp-health inference ollama up with no model loaded" {
  local port root baseline_status
  health_skills_ok_env
  kp_run "$KP_BIN/kp-health" --json
  baseline_status="$status"
  unset KP_INFERENCE_FIXTURE
  root="${BATS_TEST_TMPDIR}/inf-ollama-empty"
  mkdir -p "${root}/api"
  inference_register_temp_dir "$root"
  printf '%s' '{"models":[]}' >"${root}/api/ps"
  health_real_curl_path
  start_inference_static_server "$root"
  sleep 0.3
  export KP_OLLAMA_URL="http://127.0.0.1:${INFERENCE_SERVER_PORT}"
  export KP_INFERENCE_BACKEND="auto"
  kp_run "$KP_BIN/kp-health" --json
  [ "$status" -eq "$baseline_status" ]
  [[ "$output" == *'"backend" : "ollama"'* ]]
  [[ "$output" == *'"reachable" : true'* ]]
  [[ "$output" == *'"model" : null'* ]]
  [[ "$output" == *"no model loaded"* ]]
}

@test "kp-health inference openai-compat only when ollama list fails" {
  local port root fail_ollama json_out text_out baseline_status
  health_skills_ok_env
  kp_run "$KP_BIN/kp-health" --json
  baseline_status="$status"
  unset KP_INFERENCE_FIXTURE
  root="${BATS_TEST_TMPDIR}/inf-openai-only"
  mkdir -p "${root}/v1"
  inference_register_temp_dir "$root"
  printf '%s' '{"data":[{"id":"ik-local","object":"model"}]}' >"${root}/v1/models"
  fail_ollama="${BATS_TEST_TMPDIR}/fail-ollama"
  mkdir -p "$fail_ollama"
  inference_register_temp_dir "$fail_ollama"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"${fail_ollama}/ollama"
  chmod +x "${fail_ollama}/ollama"
  health_real_curl_path
  PATH="${fail_ollama}:${PATH}"
  export PATH
  start_inference_static_server "$root"
  sleep 0.3
  export KP_OLLAMA_URL="http://127.0.0.1:9"
  export KP_OPENAI_BASE_URL="http://127.0.0.1:${INFERENCE_SERVER_PORT}"
  export KP_INFERENCE_BACKEND="auto"
  kp_run "$KP_BIN/kp-health" --json
  json_out="$output"
  [ "$status" -eq "$baseline_status" ]
  kp_run "$KP_BIN/kp-health"
  text_out="$output"
  [ "$status" -eq "$baseline_status" ]
  [[ "$json_out" == *'"backend" : "openai-compat"'* ]]
  [[ "$json_out" == *'"reachable" : true'* ]]
  [[ "$json_out" == *'"model" : "ik-local"'* ]]
  [[ "$text_out" == *"[info] ollama"* ]]
  [[ "$text_out" != *"[fail] ollama"* ]]
  [[ "$text_out" == *"[warn] provider local-ollama"* ]]
  [[ "$text_out" == *"ollama list indisponível; tag não confirmada"* ]]
  [[ "$text_out" != *"[ok] provider local-ollama"* ]]
}

@test "kp-health inference unreachable when all local probes fail" {
  local text_out json_out
  health_skills_ok_env
  unset KP_INFERENCE_FIXTURE
  fail_ollama="${BATS_TEST_TMPDIR}/fail-ollama-2"
  mkdir -p "$fail_ollama"
  inference_register_temp_dir "$fail_ollama"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"${fail_ollama}/ollama"
  chmod +x "${fail_ollama}/ollama"
  health_real_curl_path
  PATH="${fail_ollama}:${PATH}"
  export PATH
  export KP_OLLAMA_URL="http://127.0.0.1:9"
  export KP_OPENAI_BASE_URL=""
  export KP_INFERENCE_BACKEND="auto"
  kp_run "$KP_BIN/kp-health" --json
  json_out="$output"
  [[ "$json_out" == *'"reachable" : false'* ]]
  kp_run "$KP_BIN/kp-health"
  text_out="$output"
  [ "$status" -ne 0 ]
  [[ "$text_out" == *"[fail] ollama"* ]]
}

@test "kp-health inference does not HTTP-probe non-local base URLs" {
  health_skills_ok_env
  unset KP_INFERENCE_FIXTURE
  KP_INFERENCE_HTTP_LOG="${BATS_TEST_TMPDIR}/inference-http.log"
  export KP_INFERENCE_HTTP_LOG
  : >"$KP_INFERENCE_HTTP_LOG"
  export KP_INFERENCE_BACKEND="openai-compat"
  export KP_OPENAI_BASE_URL="https://example.invalid"
  export KP_OLLAMA_URL=""
  kp_run "$KP_BIN/kp-health" --json
  [ ! -s "$KP_INFERENCE_HTTP_LOG" ]
  [[ "$output" == *"non-local endpoint not probed"* ]]
  [[ "$output" == *'"reachable" : null'* ]]
}

# --- #227 native build stamp v2 staleness (hermetic temp git repo) ---

stamp227_sha() {
  sha256sum "$1" | awk '{print $1}'
}

stamp227_init_repo() {
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  STAMP227_ROOT="${BATS_TEST_TMPDIR}/stamp227"
  rm -rf "$STAMP227_ROOT"
  mkdir -p "$STAMP227_ROOT/go/kp-recon" "$STAMP227_ROOT/fpc/kp-health" "$STAMP227_ROOT/bin"
  printf 'module kp.stamp227\n' >"$STAMP227_ROOT/go/kp-recon/go.mod"
  printf '#!/bin/sh\nexit 0\n' >"$STAMP227_ROOT/go/kp-recon/kp-recon"
  printf '#!/bin/sh\nexit 0\n' >"$STAMP227_ROOT/fpc/kp-health/kp_health"
  chmod +x "$STAMP227_ROOT/go/kp-recon/kp-recon" "$STAMP227_ROOT/fpc/kp-health/kp_health"
  git -C "$STAMP227_ROOT" init -q
  git -C "$STAMP227_ROOT" config user.email 'bats@kp.test'
  git -C "$STAMP227_ROOT" config user.name 'bats'
  git -C "$STAMP227_ROOT" add -A
  git -C "$STAMP227_ROOT" commit -q -m 'initial'
  STAMP227_BASE="$(git -C "$STAMP227_ROOT" rev-parse HEAD)"
}

stamp227_write_v2_stamp() {
  local commit="$1" dirty="${2:-false}" recon_hash health_hash
  recon_hash="$(stamp227_sha "$STAMP227_ROOT/go/kp-recon/kp-recon")"
  health_hash="$(stamp227_sha "$STAMP227_ROOT/fpc/kp-health/kp_health")"
  printf '%s\n' \
    "{\"commit\":\"${commit}\",\"dirty\":${dirty},\"binaries\":[" \
    "{\"name\":\"kp-recon\",\"path\":\"go/kp-recon/kp-recon\",\"sha256\":\"${recon_hash}\",\"sources\":[\"go\"]}," \
    "{\"name\":\"kp-health\",\"path\":\"fpc/kp-health/kp_health\",\"sha256\":\"${health_hash}\",\"sources\":[\"fpc/kp-health\",\"fpc/common\"]}" \
    "]}" >"$STAMP227_ROOT/bin/.kp-build-stamp"
}

stamp227_run_substrate_health() {
  local oldpwd="$PWD" _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  health_skills_ok_env
  KP_ROOT="$STAMP227_ROOT"
  export KP_ROOT
  KP_HEALTH_ZERO_SKILLS_LOCK="${BATS_TEST_TMPDIR}/does-not-exist-stamp227-$$.lock"
  export KP_HEALTH_ZERO_SKILLS_LOCK
  cat >"${BATS_TEST_TMPDIR}/stamp227-inference.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture-model","num_ctx_loaded":4096,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"hermetic fixture"}
EOF
  KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/stamp227-inference.json"
  export KP_INFERENCE_FIXTURE
  cd "$STAMP227_ROOT" || return 1
  kp_run "$KP_BIN/kp-health"
  cd "$oldpwd" || true
}

@test "regression #227: v2 stamp lists only go binaries stale after go source change" {
  stamp227_init_repo
  stamp227_write_v2_stamp "$STAMP227_BASE"
  printf 'package main\n' >"$STAMP227_ROOT/go/kp-recon/main.go"
  git -C "$STAMP227_ROOT" add go/kp-recon/main.go
  git -C "$STAMP227_ROOT" commit -q -m 'go change'
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"kp-recon carimbo="* ]]
  [[ "$output" != *"kp-health carimbo="* ]]
}

@test "regression #227: v2 stamp ignores docs-only commits" {
  stamp227_init_repo
  stamp227_write_v2_stamp "$STAMP227_BASE"
  printf '# docs\n' >"$STAMP227_ROOT/README.md"
  git -C "$STAMP227_ROOT" add README.md
  git -C "$STAMP227_ROOT" commit -q -m 'docs only'
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" != *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"[info] native-build-stamp"* ]]
  [[ "$output" == *"alinhados ao código"* ]]
}

@test "regression #227: v1 stamp keeps coarse HEAD mismatch warning" {
  stamp227_init_repo
  printf '{"commit":"%s","dirty":false}\n' "$STAMP227_BASE" >"$STAMP227_ROOT/bin/.kp-build-stamp"
  printf '# docs\n' >"$STAMP227_ROOT/README.md"
  git -C "$STAMP227_ROOT" add README.md
  git -C "$STAMP227_ROOT" commit -q -m 'advance head'
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"possivelmente defasados"* ]]
}

@test "regression #227: dirty v2 stamp emits one info not per-binary warns" {
  stamp227_init_repo
  stamp227_write_v2_stamp "$STAMP227_BASE" true
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] native-build-stamp"* ]]
  [[ "$output" == *"carimbo de build com árvore dirty"* ]]
  [[ "$output" != *"[warn] native-build-stamp"* ]]
}

@test "regression #227: go _test.go only does not stale natives" {
  stamp227_init_repo
  stamp227_write_v2_stamp "$STAMP227_BASE"
  printf 'package recon\n' >"$STAMP227_ROOT/go/kp-recon/foo_test.go"
  git -C "$STAMP227_ROOT" add go/kp-recon/foo_test.go
  git -C "$STAMP227_ROOT" commit -q -m 'test only'
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" != *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"[info] native-build-stamp"* ]]
}

@test "regression #227: missing stamp commit warns once in kp-health" {
  stamp227_init_repo
  stamp227_write_v2_stamp 'cccccccccccccccccccccccccccccccccccccccc'
  printf 'package main\n' >"$STAMP227_ROOT/go/kp-recon/main.go"
  git -C "$STAMP227_ROOT" add go/kp-recon/main.go
  git -C "$STAMP227_ROOT" commit -q -m 'go change'
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"não existe neste repositório"* ]]
  [[ "$output" != *"kp-recon carimbo="* ]]
}

@test "regression #227: v2 stamp warns on sha256 mismatch" {
  stamp227_init_repo
  stamp227_write_v2_stamp "$STAMP227_BASE"
  printf '\n# touched\n' >>"$STAMP227_ROOT/go/kp-recon/kp-recon"
  stamp227_run_substrate_health
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] native-build-stamp"* ]]
  [[ "$output" == *"sha256 diverge"* ]]
}

health_harness_providers_env() {
  health_skills_ok_env
  cat >"${BATS_TEST_TMPDIR}/inference-up-harness.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture-model","num_ctx_loaded":4096,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"hermetic fixture"}
EOF
  KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/inference-up-harness.json"
  export KP_INFERENCE_FIXTURE
  unset KP_HARNESS_CMD
}

@test "kp-health fails when list-tools omits the skill name (#393)" {
  health_harness_providers_env
  export KP_ZERO_STUB_NO_SKILL_TOOL=1
  export KP_ZERO_STUB_PROVIDERS=local
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tool skill ausente"* ]]
}

@test "regression #269: active local harness provider does not warn external" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] provider local-ollama"* ]]
  [[ "$output" != *"provider ativo é externo"* ]]
}

@test "regression #376: active local provider fails when the tag is absent from ollama list" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local-missing
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] provider code-review-granite"* ]]
  [[ "$output" == *"tag ausente no ollama list"* ]]
  [[ "$output" != *"[ok] provider code-review-granite"* ]]
}

@test "regression #548: local router model auto is not an ollama tag" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local-auto
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[ok] provider freellmapi-auto"* ]]
  [[ "$output" != *"tag ausente no ollama list"* ]]
}

@test "regression #376: idle local provider warns and points at kp-doctor" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local-missing-idle
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] provider code-review-granite"* ]]
  [[ "$output" == *"tag ausente no ollama list"* ]]
  [[ "$output" == *"rode kp-doctor"* ]]
  [[ "$output" != *"[ok] provider code-review-granite"* ]]
}

@test "regression #376: PATH shadow of kp-code-review warns with both paths" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] bin/kp-code-review"* ]]
  [[ "$output" == *"${KP_STUB_PATH}/kp-code-review"* ]]
  [[ "$output" == *"${KP_BIN}/kp-code-review"* ]]
}

@test "regression #269: active external harness provider warns once" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=external
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] harness-provider-active"* ]]
  [[ "$output" == *"provider ativo é externo (openrouter → openrouter.ai)"* ]]
  [[ "$output" != *"/api/v1"* ]]
  [[ "$output" != *"sk-"* ]]
}

@test "regression #269: broken providers list is info only" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=broken
  export KP_ZERO_STUB_PROVIDERS
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[info] harness-providers"* ]]
  [[ "$output" == *"não foi possível ler providers list"* ]]
}

@test "regression #227: kp-health --json ignores dispatcher stale stamp warning" {
  local stamp_path stamp_backup
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  stamp_path="${KP_ROOT}/bin/.kp-build-stamp"
  stamp_backup=""
  if [[ -f "$stamp_path" ]]; then
    stamp_backup="${BATS_TEST_TMPDIR}/kp-build-stamp-restore.json"
    cp "$stamp_path" "$stamp_backup"
    python3 - <<PY
import json, pathlib
p = pathlib.Path("${stamp_path}")
data = json.loads(p.read_text(encoding="utf-8"))
data["commit"] = "0" * 40
p.write_text(json.dumps(data), encoding="utf-8")
PY
  fi
  kp_run_stdout "$KP_BIN/kp-health" --json
  if [[ -n "$stamp_backup" ]]; then
    cp "$stamp_backup" "$stamp_path"
  fi
  [ "$status" -eq 0 ]
  [[ "$output" != *"kp: aviso"* ]]
  printf '%s' "$output" | python3 -c 'import json,sys; json.load(sys.stdin)'
}

@test "regression #269: kp-health --json stays valid with provider checks" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  kp_run_stdout "$KP_BIN/kp-health" --json
  [ "$status" -eq 0 ]
  printf '%s' "$output" | python3 -c '
import json, sys
raw = sys.stdin.buffer.read()
raw.decode("utf-8")
data = json.loads(raw.decode("utf-8"))
found = False
for c in data.get("checks", []):
    name = c.get("name", "")
    if not name.startswith("provider "):
        continue
    if "key configurada: não" in c.get("detail", ""):
        found = True
        break
if not found:
    raise SystemExit("provider check detail missing key configurada: não (decoded)")
'
  [[ "$output" == *'"inference"'* ]]
  [[ "$output" == *'"provider local-ollama"'* ]]
}

@test "regression #376: active local tag without tools capability fails" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  export KP_OLLAMA_STUB_NO_TOOLS="stub-model:latest"
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] provider local-ollama"* ]]
  [[ "$output" == *"capability tools ausente"* ]]
}

@test "regression #376: idle local tag without tools capability warns" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local-present-idle
  export KP_ZERO_STUB_PROVIDERS
  export KP_OLLAMA_STUB_NO_TOOLS="stub-model:latest"
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] provider local-ollama"* ]]
  [[ "$output" == *"capability tools ausente"* ]]
  [[ "$output" == *"rode kp-doctor"* ]]
}

@test "regression #376: ollama show unavailable warns and does not fail" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local
  export KP_ZERO_STUB_PROVIDERS
  export KP_OLLAMA_STUB_SHOW_FAIL=1
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] provider local-ollama"* ]]
  [[ "$output" == *"ollama show indisponível"* ]]
}

@test "regression #376: an absent tag is not sent to ollama show" {
  health_harness_providers_env
  KP_ZERO_STUB_PROVIDERS=local-missing
  export KP_ZERO_STUB_PROVIDERS
  export KP_OLLAMA_STUB_LOG="${BATS_TEST_TMPDIR}/ollama-show-${BATS_TEST_NUMBER}.log"
  : >"$KP_OLLAMA_STUB_LOG"
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"tag ausente no ollama list"* ]]
  ! grep -q '^show ' "$KP_OLLAMA_STUB_LOG"
}

# Tarefa 5.8 (#469): kp-health is harness-agnostic (KP_HARNESS_CMD, default zero).
# What exists only in zero (the tool-list probe, installing the harness) is info elsewhere.

health_opencode_stub() {
  local stub="${BATS_TEST_TMPDIR}/oc-bin"
  mkdir -p "$stub"
  cat >"${stub}/opencode" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"${BATS_TEST_TMPDIR}/opencode-calls.log"
case "\${1:-}" in
  --version) echo "opencode v2.3.0"; exit 0 ;;
esac
printf '%s\n' USAGE '  opencode <subcommand> [flags] [<directory>]'
exit 1
STUB
  chmod +x "${stub}/opencode"
  PATH="${stub}:${PATH}"
  export PATH
}

@test "D5.8-1 kp-health --json with KP_HARNESS_CMD=opencode does not fail for lack of zero (#469)" {
  health_harness_providers_env
  health_opencode_stub
  export KP_HARNESS_CMD=opencode
  kp_run_stdout "$KP_BIN/kp-health" --json
  [ "$status" -eq 0 ]
  echo "$output" | python3 -c '
import json, sys
def walk(o):
    if isinstance(o, dict):
        if "status" in o and "name" in o:
            yield o
        for v in o.values():
            yield from walk(v)
    elif isinstance(o, list):
        for v in o:
            yield from walk(v)
checks = list(walk(json.load(sys.stdin)))
bad = [c for c in checks if c.get("status") == "fail"]
assert not bad, bad
names = {c.get("name"): c.get("status") for c in checks}
assert names.get("opencode") == "ok", names
assert names.get("harness-tools") == "info", names
'
  run grep -c -- "--plan --list-tools" "${BATS_TEST_TMPDIR}/opencode-calls.log"
  [ "$output" = "0" ]
}

@test "D5.8-2 kp-health with KP_HARNESS_CMD=zero keeps the tool-list probe (#469)" {
  health_harness_providers_env
  export KP_HARNESS_CMD=zero
  export KP_ZERO_STUB_NO_SKILL_TOOL=1
  export KP_ZERO_STUB_PROVIDERS=local
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] harness-tools"* ]]
}

@test "D5.8-3 kp-health fails clearly when KP_HARNESS_CMD is not on PATH (#469)" {
  health_harness_providers_env
  export KP_HARNESS_CMD=kp-harness-inexistente-58
  kp_run "$KP_BIN/kp-health"
  [ "$status" -ne 0 ]
  [[ "$output" == *"[fail] kp-harness-inexistente-58 — não encontrado no PATH"* ]]
}

@test "D5.8-4 kp-health --install-missing never installs zero for another harness (#469)" {
  health_harness_providers_env
  export KP_HARNESS_CMD=kp-harness-inexistente-58
  kp_run "$KP_BIN/kp-health" --install-missing --dry-run
  [[ "$output" == *"kp-harness-inexistente-58"* ]]
  [[ "$output" == *"--install-missing só instala o zero"* ]]
  [[ "$output" != *"zero-install"* ]]
}

@test "D5.10-4 kp-health warns about the recommended release on 0.13.0 and keeps exit 0 (#472)" {
  health_harness_providers_env
  export KP_ZERO_STUB_VERSION=0.13.0
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[warn] harness-recommended"* ]]
  [[ "$output" == *"0.14.0"* ]]
}

@test "D5.10-5 kp-health omits harness-recommended on 0.14.0 and keeps exit 0 (#472)" {
  health_harness_providers_env
  export KP_ZERO_STUB_VERSION=0.14.0
  kp_run "$KP_BIN/kp-health"
  [ "$status" -eq 0 ]
  [[ "$output" != *"harness-recommended"* ]]
}

@test "D5.10-1 kp-health --json --install-missing keeps stdout one JSON document; the human text goes to stderr" {
  health_harness_providers_env
  export KP_HARNESS_CMD=kp-harness-inexistente-58
  run --separate-stderr "$KP_BIN/kp-health" --json --install-missing --dry-run
  printf '%s' "$output" | python3 -c 'import json,sys; json.load(sys.stdin)'
  [[ "$output" != *"--install-missing só instala o zero"* ]]
  [[ "$stderr" == *"--install-missing só instala o zero"* ]]
}
