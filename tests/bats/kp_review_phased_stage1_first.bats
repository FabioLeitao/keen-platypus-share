#!/usr/bin/env bats
# 5.36, fatia A, contrato 0 (#515, desenho na issue): no modo PR, os achados do estágio 1 determinístico saem
# primeiro, no stdout e num relatório provisório (--json-out), antes da primeira chamada do estágio 2. Um LLM
# lento (processo morto por TERM, como o `timeout` do cano) ou morto (toda chamada falha) nunca apaga nem
# esconde esses achados; `outcome.stage1` e `outcome.llm` dizem até onde cada parte foi. O estágio 1 roda
# sempre, também com --diff-only (ordem do operador, 25/nov): sem checkout, o KP lê os arquivos do PR na
# cabeça pela API.
#
# O kp-code-review é um stub que planta um achado do ruff (S608, linha 3) no JSON que o KP exporta. O LLM é
# o fakeagent (ACP); FAKE_SLOW segura a resposta por 30 s.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

PROV_P1='{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}'
CAND_SLOW='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file} FAKE_SLOW"}]}'
CAND_ONLY='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'

s1_env() {
  ra_env_pr acp
  ra_providers "$PROV_P1"
  export KP_REVIEW_LADDER_PROFILES=p1
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_CONTENT_ROOT="$KP_ROOT"
  S1_OUT="${BATS_TEST_TMPDIR}/stdout.txt"
  S1_ERR="${BATS_TEST_TMPDIR}/stderr.txt"
  local stub="${BATS_TEST_TMPDIR}/kp-code-review-planted"
  cat >"$stub" <<'EOF'
#!/bin/sh
# planted finding: ruff S608 on line 3 of the file under review (the matched text never leaves the KP);
# the file is the last argument (the KP passes "--" before it)
for f in "$@"; do :; done
if [ -n "${KP_CODE_REVIEW_RUFF_JSON:-}" ]; then
  printf '[{"code":"S608","filename":"%s","location":{"row":3,"column":1},"end_location":{"row":3,"column":9},"message":"SEGREDO-CASADO-NAO-SAI","url":null,"fix":null,"noqa_row":3}]\n' "$f" >"$KP_CODE_REVIEW_RUFF_JSON"
fi
echo "ruff: S608 $f:3"
exit 0
EOF
  chmod +x "$stub"
  export KP_CODE_REVIEW_BIN="$stub"
  unset KP_REVIEW_PHASED_STAGE1_PARALLEL
}

# s1_slow_stub <ms>: the planted stub that takes <ms> per file and records how many run at once (mkdir is
# atomic; the counts go to $S1_PEAKS)
s1_slow_stub() {
  local stub="${BATS_TEST_TMPDIR}/kp-code-review-slow"
  export S1_CONC="${BATS_TEST_TMPDIR}/conc" S1_PEAKS="${BATS_TEST_TMPDIR}/peaks" S1_MS="$1"
  mkdir -p "$S1_CONC"
  : >"$S1_PEAKS"
  cat >"$stub" <<'EOF'
#!/bin/sh
for f in "$@"; do :; done
mkdir "$S1_CONC/$$"
ls "$S1_CONC" | wc -l >>"$S1_PEAKS"
sleep "$(awk "BEGIN{print $S1_MS/1000}")"
rmdir "$S1_CONC/$$"
if [ -n "${KP_CODE_REVIEW_RUFF_JSON:-}" ]; then
  printf '[{"code":"S608","filename":"%s","location":{"row":3,"column":1},"end_location":{"row":3,"column":9},"message":"m","url":null,"fix":null,"noqa_row":3}]\n' "$f" >"$KP_CODE_REVIEW_RUFF_JSON"
fi
echo "ruff: S608 $f:3"
exit 0
EOF
  chmod +x "$stub"
  export KP_CODE_REVIEW_BIN="$stub"
}

# s1_files <n>: a PR of the first n files of S1_FILES (they exist in the checkout: the grounding reads them)
S1_FILES=(docs/adr/ADR-0000-genesis-and-repo-origin.md docs/adr/ADR-0001-naming-locked.md
  docs/adr/ADR-0002-license-model.md docs/adr/ADR-0003-umadr-canonical-reference-stub.md
  docs/adr/ADR-0004-mission-domain-and-substrate.md docs/adr/ADR-0005-mechanical-vs-judgment-pipeline.md)
s1_files() {
  local i list=""
  for ((i = 0; i < $1; i++)); do list+="${list:+\n}modified\t${S1_FILES[$i]}"; done
  export KP_GH_STUB_FILES="$list"
}

s1_peak() { sort -n "$S1_PEAKS" | tail -1; }

# the stage 1 block of a stdout file (the heading up to the first blank line)
s1_block() { awk '/estágio 1 \(determinístico\)/{on=1} on&&/^$/{exit} on' "$1"; }

# s1_run <timeout-s> [args...]: the PR run, stdout and stderr in separate files; S1_RC is the exit code.
s1_run() {
  local t="$1"
  shift
  S1_RC=0
  LC_ALL=C timeout -s TERM "$t" "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus \
    --json-out "$RA_REPORT" "$@" >"$S1_OUT" 2>"$S1_ERR" || S1_RC=$?
}

# s1_block_ok <stdout file>: the stage 1 block, with the planted finding and without the matched text
s1_block_ok() {
  grep -qF '=== kp-review-phased: estágio 1 (determinístico) ===' "$1" || { cat "$1" "$S1_ERR" >&2; return 1; }
  grep -qF -- '- **stage1:** complete files=1/1 findings=1' "$1" || { cat "$1" >&2; return 1; }
  grep -qF -- 'README.md:3 S608 (ruff)' "$1" || { cat "$1" >&2; return 1; }
  ! grep -qF 'SEGREDO-CASADO-NAO-SAI' "$1"
}

# s1_report_ok <report> <llm state>: valid report with the scanner signal and outcome.stage1 complete
s1_report_ok() {
  [ -s "$1" ] || { echo "sem --json-out" >&2; cat "$S1_ERR" >&2; return 1; }
  ra_json "$1" '
llm = sys.argv[2]
sc = [s for s in doc["signals"] if s["source"] == "scanner"]
assert any(s["rule"] == "S608" and s["file"] == "README.md" and str(s["line"]) == "3" for s in sc), doc["signals"]
o = doc["outcome"]
assert o["stage1"] == {"state": "complete", "files_scanned": 1, "files_total": 1, "findings": 1}, o
assert o["llm"]["state"] == llm, o
assert llm == "complete" or o["conclusive"] is False, o
assert "SEGREDO-CASADO-NAO-SAI" not in open(sys.argv[1], encoding="utf-8").read()
' "$2"
  ra_validate "$1"
}

@test "D5.36-19: na primeira chamada do estágio 2 o stdout já tem o bloco do estágio 1 e o relatório provisório existe" {
  s1_env
  ra_matrix "$CAND_ONLY"
  local hook="${BATS_TEST_TMPDIR}/on-prompt"
  export S1_SNAP_OUT="${BATS_TEST_TMPDIR}/snap-stdout.txt" S1_SNAP_REP="${BATS_TEST_TMPDIR}/snap-report.json"
  export S1_OUT RA_REPORT
  cat >"$hook" <<'EOF'
#!/bin/sh
[ -e "$S1_SNAP_OUT" ] && exit 0
cp "$S1_OUT" "$S1_SNAP_OUT"
cp "$RA_REPORT" "$S1_SNAP_REP" 2>/dev/null || : >"$S1_SNAP_REP"
exit 0
EOF
  chmod +x "$hook"
  export FAKE_ACP_ON_PROMPT_CMD="$hook"
  s1_run 60
  [ "$S1_RC" -eq 0 ]
  s1_block_ok "$S1_SNAP_OUT"
  ra_json "$S1_SNAP_REP" '
assert doc["status"] == "partial", doc["status"]
assert doc["outcome"]["llm"]["state"] == "in_progress", doc["outcome"]
assert doc["outcome"]["reason"] == "llm_not_run", doc["outcome"]
'
  s1_report_ok "$S1_SNAP_REP" in_progress
  # o relatório final substituiu o provisório
  s1_report_ok "$RA_REPORT" complete
}

@test "A5.36-3: LLM lento e processo morto por TERM: o stdout e o --json-out já têm os achados do estágio 1" {
  s1_env
  ra_matrix "$CAND_SLOW"
  s1_run 15
  [ "$S1_RC" -eq 124 ]
  s1_block_ok "$S1_OUT"
  s1_report_ok "$RA_REPORT" in_progress
}

@test "A5.36-2: LLM morto (toda chamada falha): o relatório final mantém os achados e diz llm parcial" {
  s1_env
  ra_matrix "$CAND_ONLY"
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE='rate limit error: The usage limit has been reached'
  s1_run 60
  [ "$S1_RC" -ne 124 ]
  s1_block_ok "$S1_OUT"
  s1_report_ok "$RA_REPORT" partial
  # uma só pergunta: ela fica sem resposta por harness_error (o disjuntor só pularia as seguintes)
  ra_json "$RA_REPORT" 'assert doc["outcome"]["llm"]["reason"] == doc["outcome"]["reasons"][0] == "harness_error", doc["outcome"]'
}

@test "D5.36-19: rodada limpa: o bloco sai uma vez, antes do resultado, e a linha outcome_stages vem depois" {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_run 60
  [ "$S1_RC" -eq 0 ]
  [ "$(grep -cF 'estágio 1 (determinístico)' "$S1_OUT")" -eq 1 ]
  local b r l
  b=$(grep -nF 'estágio 1 (determinístico)' "$S1_OUT" | head -1 | cut -d: -f1)
  r=$(grep -nF '## Phased result' "$S1_OUT" | head -1 | cut -d: -f1)
  l=$(grep -nF -- '- **outcome_stages:** stage1=complete findings=1 files=1/1 · llm=complete' "$S1_OUT" | head -1 | cut -d: -f1)
  [ -n "$r" ] && [ -n "$l" ] && [ "$b" -lt "$r" ] && [ "$r" -lt "$l" ]
  s1_report_ok "$RA_REPORT" complete
}

# D5.36-16 fica pendente: o prazo padrão do --pr (ApplyPhasedDefaultDeadline, testes FPC verdes) não está
# ligado, porque imprime a linha "- orçamento:" que o A5.24-6 do QA proíbe sem teto do chamador. A decisão
# está com o arquiteto na #515.
d536_16() {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_run 60
  [ "$S1_RC" -eq 0 ]
  ra_json "$RA_REPORT" 'assert doc["budget"]["deadline_s"] == 300 and doc["budget"]["pct"] == 80, doc.get("budget")'
  rm -f "$RA_REPORT"
  KP_REVIEW_PHASED_DEADLINE_S=0 s1_run 60
  [ "$S1_RC" -eq 0 ]
  ra_json "$RA_REPORT" 'assert "budget" not in doc, doc.get("budget")'
}

@test "D5.36-16: no --pr sem KP_REVIEW_PHASED_DEADLINE_S o prazo é de 300 s; 0 desliga" {
  pendente 5.36 "#515" d536_16
}

@test "D5.36-27: o estágio 1 roda também com --diff-only (arquivos da cabeça do PR pela API, sem checkout)" {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_run 60 --diff-only
  [ "$S1_RC" -eq 0 ]
  s1_block_ok "$S1_OUT"
  s1_report_ok "$RA_REPORT" complete
  grep -qF 'contents/README.md' "$KP_GH_STUB_LOG"
}

@test "D5.36-17: o estágio 1 roda em paralelo até KP_REVIEW_PHASED_STAGE1_PARALLEL, com o mesmo resultado da série" {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_files 6
  s1_slow_stub 700
  KP_REVIEW_PHASED_STAGE1_PARALLEL=1 s1_run 60
  [ "$S1_RC" -eq 0 ] || { cat "$S1_ERR" >&2; false; }
  [ "$(s1_peak)" -eq 1 ]
  s1_block "$S1_OUT" >"${BATS_TEST_TMPDIR}/block-1"
  ra_json "$RA_REPORT" 'print(json.dumps([s for s in doc["signals"] if s["source"] == "scanner"], sort_keys=True))' \
    >"${BATS_TEST_TMPDIR}/sig-1"
  rm -f "$RA_REPORT"
  : >"$S1_PEAKS"
  KP_REVIEW_PHASED_STAGE1_PARALLEL=3 s1_run 60
  [ "$S1_RC" -eq 0 ] || { cat "$S1_ERR" >&2; false; }
  [ "$(s1_peak)" -eq 3 ]
  s1_block "$S1_OUT" >"${BATS_TEST_TMPDIR}/block-3"
  ra_json "$RA_REPORT" 'print(json.dumps([s for s in doc["signals"] if s["source"] == "scanner"], sort_keys=True))' \
    >"${BATS_TEST_TMPDIR}/sig-3"
  grep -qF -- '- **stage1:** complete files=6/6 findings=6' "${BATS_TEST_TMPDIR}/block-3"
  diff "${BATS_TEST_TMPDIR}/block-1" "${BATS_TEST_TMPDIR}/block-3"
  diff "${BATS_TEST_TMPDIR}/sig-1" "${BATS_TEST_TMPDIR}/sig-3"
  ra_validate "$RA_REPORT"
}

@test "D5.36-18: o prazo acaba no meio do estágio 1: saída 0, status partial, stage1 partial e llm not_run, sem estágio 2" {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_files 4
  s1_slow_stub 2000
  KP_REVIEW_PHASED_STAGE1_PARALLEL=1 KP_REVIEW_PHASED_DEADLINE_S=3 s1_run 60
  [ "$S1_RC" -eq 0 ] || { cat "$S1_OUT" "$S1_ERR" >&2; false; }
  grep -qF -- '- **stage1:** partial files=1/4 findings=1' "$S1_OUT"
  grep -qF -- '- **status:** partial' "$S1_OUT"
  grep -qF -- '- **outcome_stages:** stage1=partial findings=1 files=1/4 · llm=not_run' "$S1_OUT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "partial", doc["status"]
o = doc["outcome"]
assert o["stage1"] == {"state": "partial", "files_scanned": 1, "files_total": 4, "findings": 1}, o
assert o["llm"]["state"] == "not_run", o
assert o["conclusive"] is False and o["reason"] == "budget_exhausted", o
u = doc["unanswered"]
assert [x["target"] for x in u] == sys.argv[2:], u
assert all(x["stage"] == "stage1" and x["reason"] == "budget_exhausted" for x in u), u
assert doc["claims"] == [], doc["claims"]
' "${S1_FILES[@]:1:3}"
  # nenhuma pergunta ao LLM
  ! grep -q 'session/prompt' "$FAKE_ACP_LOG"
  ra_validate "$RA_REPORT"
}

@test "5.36 correção (b): o tempo do estágio 1 não consome o orçamento do LLM, sempre dentro do prazo total" {
  s1_env
  ra_matrix "$CAND_ONLY"
  s1_files 3
  s1_slow_stub 2500
  # estágio 1 em série: ~7,5 s; orçamento de 6 s (50% de 12 s). Antes, o LLM já nascia esgotado.
  KP_REVIEW_PHASED_STAGE1_PARALLEL=1 KP_REVIEW_PHASED_DEADLINE_S=12 KP_REVIEW_PHASED_BUDGET_PCT=50 s1_run 60
  [ "$S1_RC" -eq 0 ] || { cat "$S1_ERR" >&2; false; }
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
o = doc["outcome"]
assert o["stage1"]["state"] == "complete", o
assert o["llm"]["state"] == "complete", o
assert not doc.get("unanswered"), doc.get("unanswered")
b = doc["budget"]
assert b["deadline_s"] == 12 and b["exhausted"] is False, b
'
  ra_validate "$RA_REPORT"
}

@test "5.36 correção (c): estágio 1 completo e LLM sem nenhuma resposta: status partial e saída 0, não falha" {
  s1_env
  ra_matrix "$CAND_ONLY"
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE='rate limit error: The usage limit has been reached'
  s1_run 60
  [ "$S1_RC" -eq 0 ] || { cat "$S1_ERR" >&2; false; }
  s1_block_ok "$S1_OUT"
  grep -qF -- '- **status:** partial' "$S1_OUT"
  grep -qF -- '- **outcome_stages:** stage1=complete findings=1 files=1/1 · llm=partial reason=harness_error' "$S1_OUT"
  ra_json "$RA_REPORT" 'assert doc["status"] == "partial", doc["status"]'
  s1_report_ok "$RA_REPORT" partial
}
