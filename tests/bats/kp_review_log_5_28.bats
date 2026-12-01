#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.28 (#504): log por execução (`--log-dir`), motivo enumerado em toda recusa
# antes do estágio 2 (linha `refused` no stdout e no log) e tier-0 opcional (estado enumerado no relatório, nos
# sinais, no stdout e no log, sem mudar o resultado). Especificação: docs/desenho/5.28.md, seção "Especificação
# para a aceitação do QA" (A5.28-n), e ADR-0022. Mesma PR de épico da 5.27 (tests/bats/kp_review_fixes_5_27.bats).
#
# Pendente = `pendente 5.28 "#504" corpo`. Quando a tarefa for implementada, o dev troca por `verifica corpo`
# (se continuar pendente e o corpo passar, o teste falha: XPASS estrito). Controle que já passa hoje e entra como
# `verifica`, nunca pendente: A5.28-6.
#
# Caixa-preta: só `bin/kp-review-phased` como processo, o fake ACP (`go/kp-acp/fakeagent`) e o `gh` stub; lê o
# stdout, o stderr, o código de saída, o `--json-out`, o log do fake e o log da execução. O log vai em
# L="$BATS_TEST_TMPDIR/log"; "o log" é o único *.jsonl de L. Sem rede, sem sleep (o único "tempo" é o FAKE_SLOW do
# A5.28-9, sob `timeout`). Cenário comum em `review_log_helper.bash` (lg_env): modo --pr com --diff-only, perfis
# locais, KP_REVIEW_PHASED_PROBE=1, KP_REVIEW_PHASED_BREAKER_N=3.
#
# Cada corpo põe primeiro os controles que já valem hoje (saída, relatório ausente, contagem de prompts) e só
# depois o que é da tarefa, para o pendente falhar pelo motivo certo (a tarefa não existe) e não por preparação.
#
# O que não dá para testar de fora (fica nos testes de unidade do dev, D5.28-1..14): a lista permitida do `cmd`
# (D5.28-3), a falha de escrita no meio da execução (D5.28-7), o `unclassified` e o ramo fora de UNIX.
# Observação sobre o desenho: o `monitor` do tier-0 também fecha a rodada com --diff-only (conferido em
# 2026-11-24); o A5.28-13 e os A5.28-11/12 usam --diff-only e o A5.27-2/4 usam o grounding completo, como o desenho manda.

load test_helper
load review_accept_helper
load review_log_helper

setup_file() { ra_setup_file; }

# --- A5.28-1: uso inválido deixa motivo e log ----------------------------------------------------------------------
a528_1() {
  lg_env p1
  lg_exec --bogus --log-dir "$L" --json-out "$RA_REPORT"
  [ "$LG_RC" -eq 2 ]
  [ ! -e "$RA_REPORT" ]
  lg_last_is 'kp-review-phased: refused reason=usage_error arg=unknown'
  [ "$(stat -c %a "$(lg_log)")" = "600" ]
  lg_py '
assert len(rows) == 2, rows
assert rows[0]["ev"] == "start" and rows[0]["v"] == 1, rows[0]
o = rows[1]
assert o["ev"] == "outcome" and o["refused"] is True and o["reason"] == "usage_error" and o["exit"] == 2, o
assert o.get("arg") == "unknown", o
'
  lg_validate
}
@test "A5.28-1: --bogus --log-dir: saída 2, linha refused usage_error arg=unknown, log com start e outcome (modo 600), sem relatório" {
  verifica a528_1
}

# --- A5.28-2: o `kp-uso` de hoje (aceite da issue) ------------------------------------------------------------------
a528_2() {
  lg_env p1
  lg_full
  export KP_GH_STUB_HEAD_REF="ffffffffffffffffffffffffffffffffffffffff"
  lg_pr_full
  [ "$LG_RC" -eq 2 ]
  [ ! -e "$RA_REPORT" ]
  lg_has_line err 'grounding: ref_mismatch'
  lg_last_is 'kp-review-phased: refused reason=ref_mismatch'
  lg_py '
tools = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "tool"]
for exe in ("git", "gh"):
    hit = [t for t in tools if t["cmd"][0] == exe and t["stage"] == "prep" and type(t["exit"]) is int]
    assert hit, (exe, tools)
o = rows[-1]
assert o["ev"] == "outcome" and o["refused"] is True and o["reason"] == "ref_mismatch" and o["exit"] == 2, o
'
  lg_validate
}
@test "A5.28-2: SHA que não é o head da PR: saída 2, refused ref_mismatch, grounding no stderr, log com git e gh (prep) e outcome" {
  verifica a528_2
}

# --- A5.28-3: uma linha por chamada (aceite da issue) ---------------------------------------------------------------
a528_3() {
  lg_env p1
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  [ "$(lg_prompts)" -eq 4 ]
  lg_py '
import os
doc = json.load(open(os.environ["RA_REPORT"], encoding="utf-8"))
models = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "model"]
ok = [m for m in models if m["result"] == "ok"]
assert len(ok) == 4 and len(models) == 4, models
for m in ok:
    assert m["tier"] == 1 and m["profile"] == "p1" and m["transport"] == "acp", m
    assert type(m["ms"]) is int and m["ms"] >= 0, m
    assert isinstance(m["stage"], str) and m["stage"], m
assert sorted(m["stage"] for m in ok).count("probe") == 1, ok
o = rows[-1]
assert o["ev"] == "outcome" and o["refused"] is False, o
assert o["status"] == doc["status"] and o.get("reason") == doc["outcome"]["reason"], (o, doc["status"], doc["outcome"])
'
  lg_validate
}
@test "A5.28-3: escada p1 e 3 arquivos: 4 linhas model ok (sonda e 3 perguntas), uma por prompt do fake, e outcome com status e reason do relatório" {
  verifica a528_3
}

# --- A5.28-4: escada bloqueada no log -------------------------------------------------------------------------------
a528_4() {
  lg_env p1p2
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\tc.py\nmodified\td.py\nmodified\te.py"
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$LG_USAGE_LIMIT"
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  lg_py '
models = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "model"]
probe = [m for m in models if m["stage"] == "probe" and m["profile"] == "p1"]
assert len(probe) == 1 and probe[0]["result"] == "failed" and probe[0].get("reason") == "usage_limit", probe
q = [m for m in models if m["stage"] == "cand"]
p1 = [m for m in q if m["tier"] == 1]
p2 = [m for m in q if m["tier"] == 2]
assert len(p1) == 5 and all(m["profile"] == "p1" and m["result"] == "skipped" and m.get("reason") == "breaker_open" for m in p1), p1
assert len(p2) == 5 and all(m["profile"] == "p2" and m["result"] == "ok" for m in p2), p2
'
  lg_validate
}
@test "A5.28-4: p1 com usage limit e reserva p2: sonda failed/usage_limit, 5 perguntas com p1 skipped/breaker_open e p2 ok" {
  verifica a528_4
}

# --- A5.28-5: kp-alvo-falhou continua decidível ---------------------------------------------------------------------
a528_5() {
  lg_env p1
  lg_full
  local stub="${BATS_TEST_TMPDIR}/cr/kp-code-review"
  mkdir -p "${BATS_TEST_TMPDIR}/cr"
  printf '#!/bin/sh\necho "stage1 falhou de proposito" >&2\nexit 1\n' >"$stub"
  chmod +x "$stub"
  export KP_CODE_REVIEW_BIN="$stub"
  lg_pr_full
  [ "$LG_RC" -eq 1 ]
  [ ! -e "$RA_REPORT" ]
  lg_has_line err '^kp-bin: kp-code-review falhou'
  lg_last_is 'kp-review-phased: refused reason=stage1_failed'
  lg_py '
t = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "tool" and r["stage"] == "stage1"
     and r["cmd"][0] == "kp-code-review"]
assert t and all(r["result"] == "failed" and r["exit"] == 1 for r in t), t
o = rows[-1]
assert o["ev"] == "outcome" and o["refused"] is True and o["reason"] == "stage1_failed" and o["exit"] == 1, o
'
  lg_validate
}
@test "A5.28-5: kp-code-review falhando: saída 1, sem relatório, linha kp-bin no stderr, refused stage1_failed e a linha tool failed no log" {
  verifica a528_5
}

# --- A5.28-6: sem --log-dir nada muda (controle, já passa) ----------------------------------------------------------
a528_6() {
  lg_env p1
  lg_tmpdir
  LG_LOGARGS=()
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  [ "$(lg_prompts)" -eq 4 ]
  [ "$(lg_count_line out '^kp-review-phased: refused')" -eq 0 ]
  [ -z "$(find "$HOME" "$TMPDIR" -name '*.jsonl' 2>/dev/null)" ]
}
@test "A5.28-6 (controle, já passa): sem --log-dir nenhum *.jsonl no HOME nem no TMPDIR do teste e o stdout não tem refused" {
  verifica a528_6
}

# --- A5.28-7: nada de segredo nem texto do PR no log ----------------------------------------------------------------
a528_7() {
  lg_env p1
  local token aws ghw="${BATS_TEST_TMPDIR}/ghw"
  # montados em tempo de execução: um literal no .bats seria candidato a achado do gitleaks
  token="ghp_$(printf 'Ab%.0s' {1..18})"
  aws="AKIA$(printf 'IOSFODNN7EXAMPLE')"
  export LG_AWS_KEY="$aws"
  export GH_TOKEN="$token"
  export KP_GH_STUB_TITLE='TITULO-5-28-X'
  export KP_GH_STUB_FILES="modified\tzq_sec_a.py\nmodified\tzq_sec_b.py\nmodified\tzq_sec_c.py"
  # gh invólucro: o diff leva a chave no conteúdo; o resto é o stub compartilhado
  mkdir -p "$ghw"
  cat >"${ghw}/gh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = pr ] && [ "${2:-}" = diff ]; then
  for n in zq_sec_a.py zq_sec_b.py zq_sec_c.py; do
    printf 'diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n@@ -1 +1 @@\n+aws_key = "%s"\n' "$n" "$n" "$n" "$n" "$LG_AWS_KEY"
  done
  exit 0
fi
exec "$KP_STUB_PATH/gh" "$@"
EOF
  chmod +x "${ghw}/gh"
  export PATH="${ghw}:${PATH}"
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  [ "$(lg_prompts)" -eq 4 ]
  local f
  f="$(lg_log)"
  python3 -I -c '
import os, sys
raw = open(sys.argv[1], "rb").read()
assert raw, "log vazio"
assert all(b < 0x80 for b in raw), "byte >= 0x80 no log"
text = raw.decode("ascii")
for needle in (os.environ["GH_TOKEN"], os.environ["LG_AWS_KEY"], "TITULO-5-28-X", "zq_sec", "Stage CANDIDATES", "Responda"):
    assert needle not in text, "o log contém: " + needle[:6] + "..."
' "$f"
  lg_validate "$f"
}
@test "A5.28-7: token no ambiente, chave no diff e título do PR com marcador: o log não os contém, nem os caminhos do diff, nem o texto dos prompts; só ASCII" {
  verifica a528_7
}

# --- A5.28-8: nada no /tmp ------------------------------------------------------------------------------------------
a528_8() {
  lg_env p1
  lg_tmpdir
  # 1ª execução: uso inválido; 2ª: rodada normal. Cada uma deixa o seu log em L e nada mais.
  lg_exec --bogus --log-dir "$L"
  [ "$LG_RC" -eq 2 ]
  lg_pr
  [ "$LG_RC" -eq 0 ]
  [ -z "$(find "$TMPDIR" -mindepth 1 2>/dev/null)" ] || { echo "TMPDIR não ficou vazio: $(find "$TMPDIR" -mindepth 1)" >&2; return 1; }
  [ -z "$(find "$HOME" -type f 2>/dev/null)" ] || { echo "HOME ganhou arquivo: $(find "$HOME" -type f)" >&2; return 1; }
  local logs=("$L"/*.jsonl)
  [ "${#logs[@]}" -eq 2 ] && [ -f "${logs[0]}" ] && [ -f "${logs[1]}" ]
  [ "$(find "$L" -mindepth 1 | wc -l)" -eq 2 ]
}
@test "A5.28-8: depois de um uso inválido e de uma rodada normal, o TMPDIR continua vazio e o único arquivo novo (além do relatório) é o log de cada execução em L" {
  verifica a528_8
}

# --- A5.28-9: processo morto deixa o log ----------------------------------------------------------------------------
a528_9() {
  lg_env p1
  # o processo morto deixa os temporários no TMPDIR: o do teste fica dentro do BATS_TEST_TMPDIR, que o bats apaga
  lg_tmpdir
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb_FAKE_SLOW.py\nmodified\tc.py"
  LG_RC=0
  # o `timeout` põe o comando num grupo próprio e sinaliza o grupo todo; o fake dorme 30 s e o teste não espera
  LC_ALL=C timeout -k 2 10 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --json-out "$RA_REPORT" --log-dir "$L" >"${BATS_TEST_TMPDIR}/lg-out.slow" 2>"${BATS_TEST_TMPDIR}/lg-err.slow" 3>&- || LG_RC=$?
  [ "$LG_RC" -eq 124 ] || [ "$LG_RC" -eq 137 ]
  # contrato 0 da 5.36 (#515, comentário 7167396853, item 4): o relatório provisório é gravado antes da 1ª chamada
  # do estágio 2, então um processo morto depois do estágio 1 deixa `partial` com `outcome.llm.state in_progress`
  [ -s "$RA_REPORT" ]
  ra_json "$RA_REPORT" '
assert doc["status"] == "partial", doc.get("status")
assert doc["outcome"]["llm"]["state"] == "in_progress", doc["outcome"]
'
  ra_validate "$RA_REPORT"
  lg_py '
assert rows[0]["ev"] == "start", rows[0]
models = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "model"]
ok = [m for m in models if m["result"] == "ok"]
assert [m["stage"] for m in ok][:2] == ["probe", "cand"], models
assert not [r for r in rows if r.get("ev") == "outcome"], "um log de processo morto não tem a linha outcome"
'
}
@test "A5.28-9: KP morto por timeout no 2º arquivo: o log existe com start, a sonda e a 1ª pergunta ok, sem a linha outcome; o relatório é o provisório (partial, llm in_progress)" {
  verifica a528_9
}

# --- A5.28-10: --log-dir inutilizável ------------------------------------------------------------------------------
a528_10() {
  lg_env p1
  local real="${BATS_TEST_TMPDIR}/real-dir" link="${BATS_TEST_TMPDIR}/link-dir" plain="${BATS_TEST_TMPDIR}/plain-file" bad
  mkdir -p "$real"
  ln -s "$real" "$link"
  : >"$plain"
  for bad in "${BATS_TEST_TMPDIR}/no-such-dir" "$link" "$plain"; do
    LG_LOGARGS=(--log-dir "$bad")
    lg_pr
    [ "$LG_RC" -eq 2 ] || { echo "$bad: saída $LG_RC" >&2; return 1; }
    [ ! -e "$RA_REPORT" ]
    [ "$(lg_prompts)" -eq 0 ]
    lg_last_is 'kp-review-phased: refused reason=usage_error arg=--log-dir' || { echo "caso: $bad" >&2; return 1; }
  done
  [ -z "$(find "$real" -mindepth 1)" ]
  [ ! -e "${BATS_TEST_TMPDIR}/no-such-dir" ]
}
@test "A5.28-10: --log-dir inexistente, link simbólico ou arquivo comum: saída 2, refused usage_error arg=--log-dir, nada criado e nenhuma chamada" {
  verifica a528_10
}

# --- A5.28-11: tier-0 sem licença é normal -------------------------------------------------------------------------
a528_11() {
  lg_clean_t0 unlicensed "${BATS_TEST_TMPDIR}/log" "${BATS_TEST_TMPDIR}/report.json"
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc["outcome"]["conclusive"] is True, doc["outcome"]
'
  ra_json "$RA_REPORT" '
t = doc["outcome"]["tier0"]
assert t == {"state": "unlicensed", "cause": "license_missing", "effect": "none"}, t
'
  lg_has_line out '^- tier-0: unlicensed \(license_missing\)$'
  lg_py '
t0 = [r for r in rows if r.get("ev") == "tier0"]
assert len(t0) == 1 and t0[0]["state"] == "unlicensed" and t0[0].get("cause") == "license_missing", t0
o = rows[-1]
assert o["ev"] == "outcome" and o["refused"] is False and o["tier0"] == "unlicensed", o
assert rows.index(t0[0]) < len(rows) - 1
'
  lg_validate
}
@test "A5.28-11: tier-0 sem licença, rodada limpa: ok, conclusiva, outcome.tier0 unlicensed/license_missing/none, linha no stdout e no log" {
  verifica a528_11
}

# --- A5.28-12: tier-0 não instalado --------------------------------------------------------------------------------
a528_12() {
  lg_clean_t0 absent "${BATS_TEST_TMPDIR}/log" "${BATS_TEST_TMPDIR}/report.json"
  lg_pr
  [ "$LG_RC" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc["outcome"]["conclusive"] is True, doc["outcome"]
'
  ra_json "$RA_REPORT" '
t = doc["outcome"]["tier0"]
assert t == {"state": "absent", "cause": "remora_not_installed", "effect": "none"}, t
'
  lg_has_line out '^- tier-0: absent \(remora_not_installed\)$'
  lg_py '
t0 = [r for r in rows if r.get("ev") == "tier0"]
assert len(t0) == 1 and t0[0]["state"] == "absent" and t0[0].get("cause") == "remora_not_installed", t0
o = rows[-1]
assert o["ev"] == "outcome" and o["refused"] is False and o["tier0"] == "absent", o
'
  lg_validate
}
@test "A5.28-12: licença do stub mas Remora não instalado: outcome.tier0 absent/remora_not_installed/none, resto como o A5.28-11" {
  verifica a528_12
}

# --- A5.28-13: a ausência não muda o resultado ---------------------------------------------------------------------
# lg_summary <relatório>: o que tem de ser igual entre os 4 estados do tier-0 (JSON canônico, numa linha).
lg_summary() {
  python3 -I -c '
import json, os, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
o = doc["outcome"]
print(json.dumps({
    "status": doc["status"], "conclusive": o["conclusive"], "reasons": o.get("reasons"),
    "verdicts": [c["verdict"] for c in doc["claims"]],
    "signals": [s["state"] for s in doc.get("signals", [])],
    "prompts": sum(1 for r in rows if r["call"] == "prompt"),
}, sort_keys=True))' "$1"
}
a528_13() {
  local m ref="" got
  # 1º: o resultado é igual nos 4 estados (controle: vale hoje)
  for m in unlicensed absent skipped escalated; do
    lg_clean_t0 "$m" "${BATS_TEST_TMPDIR}/log-$m" "${BATS_TEST_TMPDIR}/report-$m.json"
    lg_pr
    [ "$LG_RC" -eq 0 ] || { echo "$m: saída $LG_RC" >&2; return 1; }
    ra_shape_check "$RA_REPORT"
    got="$(lg_summary "$RA_REPORT")"
    [ -n "$ref" ] || ref="$got"
    [ "$got" = "$ref" ] || { echo "$m difere: $got != $ref" >&2; return 1; }
  done
  # 2º: só o outcome.tier0 muda, e diz o estado (a parte da tarefa)
  for m in unlicensed absent skipped escalated; do
    LG_M="$m" ra_json "${BATS_TEST_TMPDIR}/report-$m.json" '
import os
m = os.environ["LG_M"]
t = doc["outcome"]["tier0"]
assert t["state"] == m and t["effect"] == "none", (m, t)
assert ("cause" in t) == (m in ("absent", "unlicensed")), (m, t)
' || { echo "$m: outcome.tier0 errado" >&2; return 1; }
  done
}
@test "A5.28-13: com o tier-0 unlicensed, absent, skipped e escalated o resultado (saída, status, conclusive, reasons, vereditos, sinais, prompts) é igual; só outcome.tier0 muda" {
  verifica a528_13
}

# --- A5.28-14: tier-0 obrigatório e ausente ------------------------------------------------------------------------
a528_14() {
  lg_env p1
  lg_t0 unlicensed
  export KP_REVIEW_CLJ_REQUIRED=1
  local hist="${BATS_TEST_TMPDIR}/hist.jsonl"
  export KP_REVIEW_PHASED_HISTORY="$hist"
  lg_pr
  [ "$LG_RC" -eq 1 ]
  [ ! -e "$RA_REPORT" ]
  [ "$(lg_prompts)" -eq 0 ]
  [ ! -s "$hist" ]
  lg_last_is 'kp-review-phased: refused reason=tier0_required'
  lg_py '
idx = {r["ev"]: i for i, r in enumerate(rows) if r.get("ev") in ("tier0", "outcome")}
t0 = [r for r in rows if r.get("ev") == "tier0"]
assert len(t0) == 1 and t0[0]["state"] == "unlicensed", t0
assert idx["tier0"] < idx["outcome"] == len(rows) - 1, idx
o = rows[-1]
assert o["refused"] is True and o["reason"] == "tier0_required" and o["exit"] == 1, o
'
  lg_validate
}
@test "A5.28-14: KP_REVIEW_CLJ_REQUIRED=1 sem licença: saída 1, sem relatório, refused tier0_required, linha tier0 antes do outcome, sem prompt e sem histórico" {
  verifica a528_14
}
