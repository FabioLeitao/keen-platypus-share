#!/usr/bin/env bats

load test_helper

setup() {
  export KP_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export KP_BIN="${KP_ROOT}/bin"
  export KP_FIXTURE_ROOT="${KP_ROOT}/tests/fixtures"
  export KP_STUB_PATH="${KP_FIXTURE_ROOT}/bin-stubs"
  export KP_TEST_FIXTURE_ROOT="${KP_FIXTURE_ROOT}"
  export PATH="${KP_STUB_PATH}:${KP_BIN}:${PATH}"
  export KP_TEST_STUB_SLEEP=0
  unset KP_LAYER_A_HARNESS_EXTRA_ARGS || true
  mkdir -p "${BATS_TEST_TMPDIR}/stage45"
  cat >"${BATS_TEST_TMPDIR}/stage45/inference-ok.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture","num_ctx_loaded":2048,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"hermetic fixture"}
EOF
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/stage45/inference-ok.json"
}

@test "kp-layer-c flags MISSING_VERBATIM" {
  cat >"${BATS_TEST_TMPDIR}/stage45/in.json" <<'EOF'
{"findings":[{"finding_id":"KP-001","message":"open ssh","evidence":{}}]}
EOF
  kp_run "$KP_BIN/kp-layer-c" "${BATS_TEST_TMPDIR}/stage45/in.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status": "flag"'* ]]
  [[ "$output" == *MISSING_VERBATIM* ]]
}

@test "kp-layer-c passes when verbatim evidence is present" {
  cat >"${BATS_TEST_TMPDIR}/stage45/in.json" <<'EOF'
{"findings":[{"finding_id":"KP-002","message":"ssh","evidence":{"verbatim":"22/tcp open ssh OpenSSH_9.6p1"}}]}
EOF
  kp_run "$KP_BIN/kp-layer-c" "${BATS_TEST_TMPDIR}/stage45/in.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status": "pass"'* ]]
  [[ "$output" != *MISSING_VERBATIM* ]]
}

@test "kp-layer-c flags TECH_MISMATCH against sibling fingerprint" {
  cat >"${BATS_TEST_TMPDIR}/stage45/in.json" <<'EOF'
{"findings":[{"finding_id":"KP-003","message":"nginx cve","evidence":{"verbatim":"80/tcp open http","product":"nginx"}}]}
EOF
  echo "Apache httpd 2.4.58" >"${BATS_TEST_TMPDIR}/stage45/whatweb.txt"
  kp_run "$KP_BIN/kp-layer-c" --fingerprint "${BATS_TEST_TMPDIR}/stage45/whatweb.txt" \
    "${BATS_TEST_TMPDIR}/stage45/in.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *TECH_MISMATCH* ]]
}

@test "kp-layer-c flags SCOPE_INVARIANT on CIDR in the finding" {
  cat >"${BATS_TEST_TMPDIR}/stage45/in.json" <<'EOF'
{"findings":[{"finding_id":"KP-004","message":"hosts 10.0.0.0/24","evidence":{"verbatim":"note"}}]}
EOF
  kp_run "$KP_BIN/kp-layer-c" --target 127.0.0.1 "${BATS_TEST_TMPDIR}/stage45/in.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *SCOPE_INVARIANT* ]]
}

@test "kp-layer-c rejects invalid JSON with exit 3" {
  echo 'not-json' >"${BATS_TEST_TMPDIR}/stage45/bad.json"
  kp_run "$KP_BIN/kp-layer-c" "${BATS_TEST_TMPDIR}/stage45/bad.json"
  [ "$status" -eq 3 ]
}

@test "kp-layer-a does not invoke harness when Layer C passed everything" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-002","status":"pass","reason_codes":[],"finding":{}}]}
EOF
  log="${BATS_TEST_TMPDIR}/stage45/harness.log"
  : >"$log"
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<EOF
#!/bin/sh
echo invoked >>"$log"
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nenhum finding flagado"* ]]
  [ ! -s "$log" ]
}

@test "kp-layer-a dry-run mentions flagged ids and never calls the harness binary" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  log="${BATS_TEST_TMPDIR}/stage45/harness.log"
  : >"$log"
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<EOF
#!/bin/sh
echo invoked >>"$log"
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"dry-run harness"* ]]
  [[ "$output" == *"fake-harness"* ]]
  [ ! -s "$log" ]
}

@test "kp-stage45 --layer-c-only never mentions a hardcoded zero exec" {
  cat >"${BATS_TEST_TMPDIR}/stage45/in.json" <<'EOF'
{"findings":[{"finding_id":"KP-002","message":"ssh","evidence":{"verbatim":"22/tcp open ssh"}}]}
EOF
  kp_run "$KP_BIN/kp-stage45" --findings "${BATS_TEST_TMPDIR}/stage45/in.json" --layer-c-only
  [ "$status" -eq 0 ]
  [[ "$output" == *'"tool": "kp-layer-c"'* ]]
  [[ "$output" != *"zero exec"* ]]
}

@test "Layer A/stage45 sources do not hardcode zero exec" {
  run grep -R -F 'zero exec' \
    "$KP_BIN/kp-layer-a" "$KP_BIN/kp-stage45" \
    "$KP_ROOT/scripts/lib/kp-harness-invoke.sh" \
    "$KP_ROOT/fpc/common/kpharnessinvoke.pas" \
    "$KP_ROOT/fpc/common/kplayera.pas" \
    "$KP_ROOT/fpc/common/kpstage45.pas" \
    "$KP_ROOT/fpc/kp-layer-a/kp_layer_a.pas" \
    "$KP_ROOT/fpc/kp-stage45/kp_stage45.pas" \
    "$KP_ROOT/fpc/common/kpreviewphased.pas" \
    "$KP_ROOT"/fpc/common/kpphased*.pas \
    "$KP_ROOT/fpc/kp-review-phased/kp_review_phased.pas" \
    "$KP_ROOT/templates/kp-review-phased/pr.json"
  [ "$status" -eq 1 ]
}

@test "kp-layer-a invokes harness only through KP_HARNESS_CMD and shape-checks output" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<'EOF'
#!/bin/sh
printf '%s\n' "Layer A stub: cited lines do not prove exploitability; FP if banner is a honeypot."
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"honeypot"* ]]
}

@test "kp-layer-a empty harness reply fails mechanical shape check" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/silent-harness" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/silent-harness"
  KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/silent-harness"
  export KP_HARNESS_CMD
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json"
  [ "$status" -eq 4 ]
}

@test "kp-layer-a KP_LAYER_A_HARNESS_EXTRA_ARGS is opaque passthrough after -m" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  log="${BATS_TEST_TMPDIR}/stage45/argv.log"
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >"$log"
printf '%s\n' "Layer A stub: cited lines do not prove exploitability; FP if banner is a honeypot."
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_LAYER_A_HARNESS_EXTRA_ARGS="--route lab-free --mode explicit"
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --model lab-model
  [ "$status" -eq 0 ]
  [[ "$(cat "$log")" == *"-m lab-model --route lab-free --mode explicit"* ]]
}

@test "kp-layer-a extra args win over harness default --mode" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/mode-harness" <<'EOF'
#!/bin/sh
mode=fast
while [ $# -gt 0 ]; do
  case "$1" in
    --mode) shift; mode=$1 ;;
  esac
  shift
done
if [ "$mode" = "fast" ]; then
  printf '%s\n' "default-mode-conflict: harness preferred model, not the Extra argv"
  exit 3
fi
printf '%s\n' "Layer A stub: extra-args won mode=$mode; cited lines do not prove exploitability; FP if banner is a honeypot."
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/mode-harness"
  export KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/mode-harness"
  unset KP_LAYER_A_HARNESS_EXTRA_ARGS || true
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --model lab-model
  [ "$status" -eq 1 ]
  [[ "$output" == *"default-mode-conflict"* ]]
  export KP_LAYER_A_HARNESS_EXTRA_ARGS="--mode explicit"
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --model lab-model
  [ "$status" -eq 0 ]
  [[ "$output" == *"extra-args won mode=explicit"* ]]
}

@test "kp-layer-a refuses a dead inference fixture before the harness" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/inference-down.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:1","reachable":false,"model":null,"num_ctx_loaded":null,"slots_total":null,"slots_busy":null,"queue_depth":null,"notes":"endpoint unreachable"}
EOF
  log="${BATS_TEST_TMPDIR}/stage45/harness-dead.log"
  : >"$log"
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<EOF
#!/bin/sh
echo invoked >>"$log"
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/stage45/inference-down.json"
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --dry-run
  [ "$status" -eq 5 ]
  [[ "$output" == *"inference substrate unreachable"* ]]
  [ ! -s "$log" ]
}

@test "kp-layer-a refuses when inference slots are full" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-001","status":"flag","reason_codes":["MISSING_VERBATIM"],"finding":{"finding_id":"KP-001","message":"x"}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/inference-full.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture","num_ctx_loaded":2048,"slots_total":2,"slots_busy":2,"queue_depth":0,"notes":"hermetic fixture"}
EOF
  log="${BATS_TEST_TMPDIR}/stage45/harness-full.log"
  : >"$log"
  cat >"${BATS_TEST_TMPDIR}/stage45/fake-harness" <<EOF
#!/bin/sh
echo invoked >>"$log"
exit 0
EOF
  chmod +x "${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_HARNESS_CMD="${BATS_TEST_TMPDIR}/stage45/fake-harness"
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/stage45/inference-full.json"
  kp_run "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json" --dry-run
  [ "$status" -eq 5 ]
  [[ "$output" == *"inference slots full"* ]]
  [ ! -s "$log" ]
}

@test "kp-layer-a warns and continues when num_ctx_loaded is null" {
  cat >"${BATS_TEST_TMPDIR}/stage45/c.json" <<'EOF'
{"tool":"kp-layer-c","findings":[{"finding_id":"KP-002","status":"pass","reason_codes":[],"finding":{}}]}
EOF
  cat >"${BATS_TEST_TMPDIR}/stage45/inference-null-ctx.json" <<'EOF'
{"backend":"fixture","endpoint":"http://127.0.0.1:9","reachable":true,"model":"fixture","num_ctx_loaded":null,"slots_total":2,"slots_busy":0,"queue_depth":0,"notes":"hermetic fixture"}
EOF
  export KP_INFERENCE_FIXTURE="${BATS_TEST_TMPDIR}/stage45/inference-null-ctx.json"
  kp_run_stdout "$KP_BIN/kp-layer-a" --from-layer-c "${BATS_TEST_TMPDIR}/stage45/c.json"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"num_ctx_loaded is null"* ]]
}
