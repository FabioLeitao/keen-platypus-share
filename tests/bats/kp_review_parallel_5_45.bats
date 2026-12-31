#!/usr/bin/env bats
# Tarefa 5.45 (#533): a pool de P canais exec e os lotes, pelo binário (kp-review-phased --pr --diff-only) com o
# stub zero-phased e o gh stub. Itens do desenho docs/desenho/5.45.md (revisão b10d4c94), com o rótulo no nome:
# D5.45-13, 14, 15 e 31 (o cenário da revisão da #537, bloqueante 1) e as aceitações A5.45-2 a 8, 11 e 13
# (escritas pelo dev, por ordem do operador, no lote de correção da PR #537; o A5.45-9 está em
# kp_review_refusals_5_45.bats).

load test_helper

par_env() {
  export HOME="${BATS_TEST_TMPDIR}/kp-par-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh-par-${BATS_TEST_NUMBER}.log"
  : >"$KP_GH_STUB_LOG"
  export KP_CODE_REVIEW_GITLEAKS_BIN="${KP_ROOT}/scripts/.cache/gitleaks"
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-par-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_REVIEW_LADDER_PROFILES KP_REVIEW_LADDER_ALLOW_EXTERNAL KP_REVIEW_MATRIX \
    KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_FAIL_PROVIDER KP_ZERO_STUB_NO_TOOLS_PROVIDER \
    KP_ZERO_STUB_PROVIDERS KP_ZERO_STUB_SECOND KP_ZERO_STUB_CLAIMS_BY_PROVIDER KP_ZERO_STUB_CLAIMS_EXCEPT \
    KP_ZERO_STUB_SLEEP_PROVIDER KP_ZERO_STUB_SLEEP_S KP_ZERO_STUB_SLEEP_TIMES KP_ZERO_STUB_SLEEP_MAP \
    KP_ZERO_STUB_FLOOD_BYTES KP_ZERO_STUB_FLOOD_PROVIDER KP_ZERO_STUB_FLOOD_MATCH KP_ZERO_STUB_FLOOD_SLEEP_S \
    KP_ZERO_STUB_FLOOD_AFTER KP_ZERO_STUB_PAD_TO KP_ZERO_STUB_GREP KP_ZERO_STUB_FAIL_PROVIDER \
    KP_ZERO_STUB_FAIL_MESSAGE KP_ZERO_STUB_FAIL_TIMES KP_GH_STUB_CONTENT_ROOT KP_REVIEW_PHASED_BREAKER_N \
    KP_GH_STUB_FILES KP_GH_STUB_FILES_FAIL KP_GH_STUB_DIFF_PAYLOAD_FILE ZERO_PROVIDER \
    ZERO_RESPONSE_HEADER_TIMEOUT ZERO_STREAM_IDLE_TIMEOUT
}

# n files src/fNN.sh, each answered clean in the batch format of contract 12
par_files() {
  local i files="" claims=""
  for i in $(seq -w 1 "$1"); do
    files+="modified\tsrc/f${i}.sh\n"
    claims+="NO_CLAIMS|src/f${i}.sh\\n"
  done
  export KP_GH_STUB_FILES="${files%\\n}"
  export KP_ZERO_STUB_CLAIMS="${claims%\\n}"
}

@test "D5.45-31 / A5.45-11: with an external tier and the probe on, the probe cap never reaches the lots of the first wave" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=1
  export KP_REVIEW_PHASED_DEADLINE_S=60 KP_REVIEW_PHASED_BUDGET_PCT=100 KP_REVIEW_PHASED_MAX_FILES=40
  # the scenario of the review: question cap ~60 s, probe cap ~6 s, fixed in the test (never the defaults)
  export KP_REVIEW_PHASED_CALL_CAP_PCT=100 KP_REVIEW_PHASED_PROBE_CAP_PCT=10
  export KP_REVIEW_LADDER_PROFILES="ext-c" KP_ZERO_STUB_SLEEP_PROVIDER="ext-c" KP_ZERO_STUB_SLEEP_S=9
  par_files 40
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 90 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --allow-external-tier --json-out "$report"
  [ "$status" -eq 0 ]
  [ -s "$report" ]
  local probe_cap
  probe_cap=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["budget"]["probe_cap_s"])' "$report")
  # no candidates line is cut at the probe cap, and none gets the 5.44 retry: 9 s is under the question cap
  printf '%s\n' "$output" >"${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  ! grep -E "^ *- candidates.*cortada pelo teto por chamada \(${probe_cap}s\)" "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  ! grep -E "^ *- candidates.*nova tentativa no mesmo perfil" "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  # the probe itself is cut at its own cap and is never repeated
  grep -qE "^ *- sonda tier 1 ext-c: cortada pelo teto por chamada \(${probe_cap}s\)$" \
    "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  ! grep -E "^ *- sonda.*\(2 de 2\)" "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
doc = json.load(open(sys.argv[2]))
stub_cand = [r for r in rows if r["stage"] == "candidates"]
calls = doc.get("calls", [])
cand_calls = [c for c in calls if c["label"].startswith("candidates")]
assert len(stub_cand) == len(cand_calls), (len(stub_cand), len(cand_calls))
assert all(c["ok"] for c in cand_calls), cand_calls
b = doc["budget"]
assert b["probe_cap_s"] < b["call_cap_s"], b
# the probe is in probe and never in calls[]
assert doc["probe"]["result"] in ("failed", "ok"), doc["probe"]
assert not any(c["label"].startswith("sonda") for c in calls), calls
assert doc["outcome"]["llm"]["state"] == "complete", doc["outcome"]
' "$KP_ZERO_STUB_LOG" "$report"
}

@test "D5.45-31 variant: in the pool, a lot cut by the question cap gets the 5.44 retry once (2 de 2)" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  # budget 30 s; question cap 10 % = 3 s, under the 5 s of the stub, and two tries fit in the budget
  export KP_REVIEW_PHASED_DEADLINE_S=30 KP_REVIEW_PHASED_BUDGET_PCT=100 KP_REVIEW_PHASED_CALL_CAP_PCT=10
  export KP_REVIEW_LADDER_PROFILES="ext-c" KP_ZERO_STUB_SLEEP_PROVIDER="ext-c" KP_ZERO_STUB_SLEEP_S=5
  par_files 3
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --allow-external-tier --json-out "$report"
  printf '%s\n' "$output" >"${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  # every try is cut, so the run ends partial; the test is about the retry, not the exit code
  [ -s "$report" ]
  grep -qE "^ *- candidates.*cortada pelo teto por chamada \(3s\); nova tentativa no mesmo perfil \(2 de 2\)$" \
    "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
cand = [r for r in rows if r["stage"] == "candidates"]
# one batch: the first try and the one retry, never a third
assert len(cand) == 2, len(cand)
doc = json.load(open(sys.argv[2]))
assert doc["budget"]["retried_calls"] == 1, doc["budget"]
' "$KP_ZERO_STUB_LOG" "$report"
}

@test "A5.45-13: a harness child whose output passes KP_REVIEW_PHASED_MAX_OUTPUT_BYTES is killed, harness_error" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=2 KP_REVIEW_PHASED_PROBE=0 KP_REVIEW_PHASED_MAX_FILES=40
  export KP_REVIEW_PHASED_MAX_OUTPUT_BYTES=65536
  export KP_REVIEW_LADDER_PROFILES="local-a"
  # 12 files make at least 2 batches (at most 8 files each); the batch with src/f12.sh floods, then sleeps 30 s
  export KP_ZERO_STUB_FLOOD_BYTES=70000 KP_ZERO_STUB_FLOOD_MATCH="src/f12.sh" KP_ZERO_STUB_FLOOD_SLEEP_S=30
  par_files 12
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  local t0 t1
  t0=$(date +%s)
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  t1=$(date +%s)
  # it ends before the flooding call's 30 s sleep, let alone its timeout
  [ $((t1 - t0)) -lt 25 ]
  [ -s "$report" ]
  python3 -c '
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
doc = json.load(open(sys.argv[2]))
cand = [c for c in doc.get("calls", []) if c["label"].startswith("candidates")]
bad = [c for c in cand if not c["ok"]]
assert len(bad) == 1, cand
assert bad[0].get("failure") == "harness_error", bad
# no harness child of this run is still alive
alive = []
for r in rows:
    try:
        st = open("/proc/%d/stat" % r["pid"]).read()
    except OSError:
        continue
    if st.rsplit(")", 1)[1].split()[0] not in ("Z", "X"):
        alive.append(r["pid"])
assert not alive, alive
' "$KP_ZERO_STUB_LOG" "$report"
}

# the spans of the stub calls, [(pid, start, end, stage, provider)], from the log and its .end file
par_spans_py='
import json, sys
def spans(log):
    rows = [json.loads(l) for l in open(log) if l.strip()]
    ends = {}
    try:
        for l in open(log + ".end"):
            if l.strip():
                e = json.loads(l)
                ends[e["pid"]] = e["t"]
    except OSError:
        pass
    return [(r["pid"], r["t"], ends.get(r["pid"]), r["stage"], r["provider"], r) for r in rows]
def peak(sp):
    ev = []
    for _, a, b, *_ in sp:
        if b is None:
            continue
        ev += [(a, 1), (b, -1)]
    cur = best = 0
    for _, d in sorted(ev, key=lambda x: (x[0], x[1])):
        cur += d
        best = max(best, cur)
    return best
'

@test "A5.45-2: with KP_REVIEW_PHASED_PARALLEL=3 the stub never sees more than 3 calls at once" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=3 KP_REVIEW_PHASED_PROBE=1 KP_REVIEW_PHASED_MAX_FILES=40
  export KP_REVIEW_LADDER_PROFILES="local-a" KP_ZERO_STUB_SLEEP_PROVIDER="local-a" KP_ZERO_STUB_SLEEP_S=2
  par_files 40
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 90 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ "$status" -eq 0 ]
  python3 -c "$par_spans_py"'
sp = spans(sys.argv[1])
assert len(sp) >= 4, sp
assert all(b is not None for _, _, b, *_ in sp), sp
p = peak(sp)
assert 2 <= p <= 3, p
' "$KP_ZERO_STUB_LOG"
}

@test "A5.45-3: P = 1 and P = 4 give the same report but the times, and the LLM phase with 4 takes at most half" {
  par_env
  export KP_REVIEW_PHASED_PROBE=0 KP_REVIEW_PHASED_MAX_FILES=40
  export KP_REVIEW_LADDER_PROFILES="local-a" KP_ZERO_STUB_SLEEP_PROVIDER="local-a" KP_ZERO_STUB_SLEEP_S=2
  par_files 24
  local p
  for p in 1 4; do
    export KP_REVIEW_PHASED_DEADLINE_S=120 KP_REVIEW_PHASED_BUDGET_PCT=100
    export KP_REVIEW_PHASED_PARALLEL=$p KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-p${p}.jsonl"
    : >"$KP_ZERO_STUB_LOG"
    kp_run timeout 120 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
      --json-out "${BATS_TEST_TMPDIR}/r-p${p}.json"
    [ "$status" -eq 0 ]
  done
  python3 -c "$par_spans_py"'
d1 = json.load(open(sys.argv[3]))
d4 = json.load(open(sys.argv[4]))
for k in ("status", "claims", "counters", "unanswered", "signals"):
    assert d1.get(k) == d4.get(k), (k, d1.get(k), d4.get(k))
assert d1["outcome"]["llm"]["state"] == d4["outcome"]["llm"]["state"] == "complete", (d1["outcome"], d4["outcome"])
assert d1["budget"]["parallel"] == 1 and d4["budget"]["parallel"] == 4, (d1["budget"], d4["budget"])
c1 = sorted(c["files"] for c in d1["calls"])
c4 = sorted(c["files"] for c in d4["calls"])
assert c1 == c4, (c1, c4)
def phase(sp):
    return max(b for _, _, b, *_ in sp) - min(a for _, a, *_ in sp)
s1, s4 = spans(sys.argv[1]), spans(sys.argv[2])
assert len(s1) >= 3 and len(s1) == len(s4), (len(s1), len(s4))
f1, f4 = phase(s1), phase(s4)
assert f4 <= f1 / 2, (f1, f4)
' "${BATS_TEST_TMPDIR}/zero-p1.jsonl" "${BATS_TEST_TMPDIR}/zero-p4.jsonl" \
    "${BATS_TEST_TMPDIR}/r-p1.json" "${BATS_TEST_TMPDIR}/r-p4.json"
}

@test "A5.45-4: a batch [A, B, C] answered only for A: the claim of A, B and C unanswered, llm partial" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_LADDER_PROFILES="local-a"
  par_files 3
  export KP_ZERO_STUB_CLAIMS="CLAIM|src/f1.sh:1|MEDIUM|stub claim on f1"
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ -s "$report" ]
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
claims = doc["claims"]
assert any("src/f1.sh" in json.dumps(c) and "stub claim on f1" in json.dumps(c) for c in claims), claims
targets = sorted(u["target"] for u in doc["unanswered"] if u["stage"].startswith("candidates"))
assert targets == ["src/f2.sh", "src/f3.sh"], doc["unanswered"]
# contract 12 (revisão de 03/dez, 2ª): a file of stage 2 left unanswered never leaves the status ok
assert doc["status"] == "partial", doc["status"]
assert doc["outcome"]["llm"]["state"] == "partial" and doc["outcome"]["conclusive"] is False, doc["outcome"]
' "$report"
}

@test "A5.45-5: a batch answered with a bare NO_CLAIMS answers no file, and the llm outcome is not complete" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_LADDER_PROFILES="local-a"
  par_files 3
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ -s "$report" ]
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
targets = sorted(u["target"] for u in doc["unanswered"] if u["stage"].startswith("candidates"))
assert targets == ["src/f1.sh", "src/f2.sh", "src/f3.sh"], doc["unanswered"]
# as in A5.45-4 (contract 12): the call answered, so the status is partial, not failed
assert doc["status"] == "partial", doc["status"]
assert doc["outcome"]["llm"]["state"] == "partial" and doc["outcome"]["conclusive"] is False, doc["outcome"]
' "$report"
}

@test "A5.45-6: a sentinel in an unchanged region never reaches a candidates prompt; argv has --enabled-tools skill, never read_file" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_LADDER_PROFILES="local-a"
  par_files 3
  local root="${BATS_TEST_TMPDIR}/head" i
  mkdir -p "$root/src"
  for i in 1 2 3; do
    { echo "echo stub"; for _ in $(seq 1 40); do echo "true"; done; echo "SENTINEL_545_UNCHANGED_${i}"; } \
      >"$root/src/f${i}.sh"
  done
  export KP_GH_STUB_CONTENT_ROOT="$root" KP_ZERO_STUB_GREP="SENTINEL_545_UNCHANGED"
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ "$status" -eq 0 ]
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
cand = [r for r in rows if r["stage"] == "candidates"]
assert cand, rows
assert not any(r["grep_hit"] for r in cand), cand
for r in cand:
    assert r["opts"].get("--enabled-tools") == "skill", r["opts"]
    assert "read_file" not in json.dumps(r["opts"]), r["opts"]
' "$KP_ZERO_STUB_LOG"
}

@test "A5.45-7: a batch with claims on two files: each claim with its file, and calls[] files is the batch size" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_LADDER_PROFILES="local-a"
  par_files 3
  export KP_ZERO_STUB_CLAIMS="CLAIM|src/f1.sh:1|MEDIUM|claim on one\nCLAIM|src/f2.sh:1|HIGH|claim on two\nNO_CLAIMS|src/f3.sh"
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ -s "$report" ]
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
txt = {json.dumps(c) for c in doc["claims"]}
assert any("src/f1.sh" in t and "claim on one" in t for t in txt), doc["claims"]
assert any("src/f2.sh" in t and "claim on two" in t for t in txt), doc["claims"]
cand = [c for c in doc["calls"] if c["label"].startswith("candidates")]
assert len(cand) == 1 and cand[0]["files"] == 3, cand
' "$report"
}

@test "A5.45-8 / D5.45-14: a tier that always times out, P = 4, breaker 3: at most 6 stage-2 calls to it, llm not complete, stage 1 on stdout" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0 KP_REVIEW_PHASED_MAX_FILES=40
  # budget 40 s, question cap 10 % = 4 s, under the 30 s of the stub: every call is cut, a timeout
  export KP_REVIEW_PHASED_DEADLINE_S=40 KP_REVIEW_PHASED_BUDGET_PCT=100 KP_REVIEW_PHASED_CALL_CAP_PCT=10
  export KP_REVIEW_LADDER_PROFILES="ext-c" KP_ZERO_STUB_SLEEP_PROVIDER="ext-c" KP_ZERO_STUB_SLEEP_S=30
  par_files 40
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 90 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --allow-external-tier --json-out "$report"
  printf '%s\n' "$output" >"${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  [ -s "$report" ]
  # the stage-1 block is on stdout
  grep -q "Estágio 1" "${BATS_TEST_TMPDIR}/out-${BATS_TEST_NUMBER}.txt"
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
st2 = [r for r in rows if r["provider"] == "ext-c" and r["stage"] in ("candidates", "validate", "refute", "second")]
# N + P - 1 = 3 + 4 - 1
assert 1 <= len(st2) <= 6, len(st2)
doc = json.load(open(sys.argv[2]))
assert doc["outcome"]["llm"]["state"] != "complete", doc["outcome"]
' "$KP_ZERO_STUB_LOG" "$report"
}

@test "D5.45-14: a tier answering usage limit with P = 4: at most 4 calls to it, the next tier answers" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0 KP_REVIEW_PHASED_MAX_FILES=40
  export KP_REVIEW_LADDER_PROFILES="local-b,local-a"
  export KP_ZERO_STUB_FAIL_PROVIDER="local-b" KP_ZERO_STUB_FAIL_MESSAGE="usage limit has been reached"
  # local-b answers slowly, so the first wave is in flight when the first failure is applied
  export KP_ZERO_STUB_SLEEP_PROVIDER="local-a" KP_ZERO_STUB_SLEEP_S=1
  par_files 40
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 90 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  [ -s "$report" ]
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
b = [r for r in rows if r["provider"] == "local-b"]
a = [r for r in rows if r["provider"] == "local-a" and r["stage"] == "candidates"]
assert 1 <= len(b) <= 4, len(b)
assert a, rows
doc = json.load(open(sys.argv[2]))
assert doc["outcome"]["llm"]["state"] == "complete", doc["outcome"]
' "$KP_ZERO_STUB_LOG" "$report"
}

@test "D5.45-15: a lot cut by the 5.44 cap with P = 4 is retried on the same tier before the next one, never a third time" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=4 KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_PHASED_DEADLINE_S=30 KP_REVIEW_PHASED_BUDGET_PCT=100 KP_REVIEW_PHASED_CALL_CAP_PCT=10
  export KP_REVIEW_LADDER_PROFILES="ext-c,local-a" KP_ZERO_STUB_SLEEP_PROVIDER="ext-c" KP_ZERO_STUB_SLEEP_S=5
  par_files 3
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json"
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --allow-external-tier --json-out "$report"
  [ -s "$report" ]
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
cand = [r["provider"] for r in rows if r["stage"] == "candidates"]
assert cand == ["ext-c", "ext-c", "local-a"], cand
doc = json.load(open(sys.argv[2]))
assert doc["budget"]["retried_calls"] == 1, doc["budget"]
' "$KP_ZERO_STUB_LOG" "$report"
}

@test "D5.45-13: budget 10 s, latency 3 s, P = 2: every call starts inside the budget and the run ends by 10 s + 3 s" {
  par_env
  export KP_REVIEW_PHASED_PARALLEL=2 KP_REVIEW_PHASED_PROBE=0 KP_REVIEW_PHASED_MAX_FILES=40
  export KP_REVIEW_PHASED_DEADLINE_S=10 KP_REVIEW_PHASED_BUDGET_PCT=100
  export KP_REVIEW_LADDER_PROFILES="local-a" KP_ZERO_STUB_SLEEP_PROVIDER="local-a" KP_ZERO_STUB_SLEEP_S=3
  par_files 40
  local report="${BATS_TEST_TMPDIR}/r-${BATS_TEST_NUMBER}.json" t0 t1
  t0=$(python3 -c 'import time; print(time.time())')
  kp_run timeout 60 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$report"
  t1=$(python3 -c 'import time; print(time.time())')
  [ -s "$report" ]
  python3 -c "$par_spans_py"'
t0, t1 = float(sys.argv[2]), float(sys.argv[3])
sp = spans(sys.argv[1])
assert sp, sp
# no call starts with less than 1 s of the 10 s budget left (the budget starts after stage 1, so this bound is loose)
assert all(a <= t0 + 9 for _, a, *_ in sp), [a - t0 for _, a, *_ in sp]
assert t1 - t0 <= 13, t1 - t0
' "$KP_ZERO_STUB_LOG" "$t0" "$t1"
}

@test "D5.45-24: the three path guards cover the units of 5.45 by the kpphased prefix" {
  cd "$KP_ROOT"
  grep -qF 'fpc/common/kpphased*.pas' tests/bats/kp_no_direct_llm_http.bats
  grep -qF '"$KP_ROOT"/fpc/common/kpphased*.pas' tests/bats/kp_stage45.bats
  grep -qF '.glob("kpphased*.pas")' tests/test_keen_platypus_no_third_party_mission_labels.py
  local u
  for u in kpphasedllmpool kpphasedladderstep kpphasedladderasync kpphasedstage2coord kpphasedstage2job \
    kpphasedbatch kpphasedprobe kpphasedsyntaxclaim; do
    [ -f "fpc/common/${u}.pas" ]
    ! grep -qF 'zero exec' "fpc/common/${u}.pas"
  done
}
