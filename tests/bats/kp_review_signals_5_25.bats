#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.25 (#499): sinais estruturados (`signals[]`) em todo relatório, motivo
# enumerado do resultado (`outcome`), `unanswered[]` e autodiagnóstico de `inconclusivo` crônico, com o histórico
# das rodadas. Especificação: docs/desenho/5.25.md, seção "Especificação para a aceitação do QA" (A5.25-n), e
# ADR-0021. Mesma PR de épico da 5.24 (tests/bats/kp_review_breaker_budget_5_24.bats), de que dependem os
# cenários de escada bloqueada e de orçamento.
#
# Pendente = `pendente 5.25 "#499" corpo`. Quando a tarefa for implementada, o dev troca por `verifica corpo`
# (se continuar pendente e o corpo passar, o teste falha: XPASS estrito). Controle que já passa hoje e entra
# como `verifica`, nunca pendente: A5.25-7.
#
# Caixa-preta: só `bin/kp-review-phased --pr --diff-only` como processo, o fake ACP e o `gh` stub; lê o stdout,
# o código de saída, o `--json-out`, o log do fake e o arquivo de histórico que o teste escolhe
# (KP_REVIEW_PHASED_HISTORY dentro de BATS_TEST_TMPDIR). Nada de rede, de sleep, nem do histórico real do
# usuário (o setup comum e o HOME do teste ficam em BATS_TEST_TMPDIR). Os perfis são locais (127.0.0.1; modelo
# `auto` é roteador externo, ADR-0019, por isso llama3).
#
# Cenários (todos com KP_REVIEW_PHASED_PROBE=1 e KP_REVIEW_PHASED_BREAKER_N=3):
#   limpo     p1, 2 arquivos, estágios `cand` (per_file) e `val` (per_claim, sem `when`), uma alegação MEDIUM
#             por pergunta de candidatos (a mesma resposta nos dois arquivos, então 2 alegações) e veredito
#             CONFIRMED.
#   cortado   o `limpo` com FAKE_SLOW no prompt da validação e teto de 20 s a 50% (orçamento de 10 s).
#   bloqueado p1 com `usage limit has been reached`, 5 arquivos de nomes únicos (zq_a.py..zq_e.py), só o `cand`.
#
# Fora do que dá para testar de fora: os sinais dos scanners (o --diff-only não roda o estágio 1) e a escrita
# do histórico quando o diretório é inacessível: ficam nos testes de unidade do dev (D5.25-4 e seguintes).

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

PROV_P1='{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}'
PROV_P1_P2='{"providers":[
  {"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true},
  {"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}'
CAND_ONLY='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'
CAND_VAL='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"},
  {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc}"}]}'
CAND_VAL_SLOW='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"},
  {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc} FAKE_SLOW"}]}'
USAGE_LIMIT='rate limit error: The usage limit has been reached'
PR_TITLE='Titulo-secreto-do-PR-5-25'

# s25_base <p1|p1p2>: ambiente comum; o histórico vai para $S25_HIST (dentro de BATS_TEST_TMPDIR).
s25_base() {
  ra_env_pr acp
  case "$1" in
    p1) ra_providers "$PROV_P1"; export KP_REVIEW_LADDER_PROFILES=p1 ;;
    p1p2) ra_providers "$PROV_P1_P2"; export KP_REVIEW_LADDER_PROFILES=p1,p2 ;;
  esac
  export KP_REVIEW_PHASED_PROBE=1 KP_REVIEW_PHASED_BREAKER_N=3
  export KP_GH_STUB_TITLE="$PR_TITLE"
  S25_HIST="${BATS_TEST_TMPDIR}/hist.jsonl"
  export KP_REVIEW_PHASED_HISTORY="$S25_HIST"
  : >"$FAKE_ACP_LOG"
}

s25_limpo() {
  s25_base p1
  ra_matrix "$CAND_VAL"
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py"
  export FAKE_ACP_CLAIMS='CLAIM|a.py:1|MEDIUM|problema plantado'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|a.py:1|confirmado'
}

s25_cortado() {
  s25_limpo
  ra_matrix "$CAND_VAL_SLOW"
  export KP_REVIEW_PHASED_DEADLINE_S=20 KP_REVIEW_PHASED_BUDGET_PCT=50
}

s25_bloqueado() {
  s25_base p1
  ra_matrix "$CAND_ONLY"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\tzq_a.py\nmodified\tzq_b.py\nmodified\tzq_c.py\nmodified\tzq_d.py\nmodified\tzq_e.py"
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$USAGE_LIMIT"
  export RA_SHAPE_LOOSE=1
}

# Os cenários A5.24-1 e A5.24-5 (tests/bats/kp_review_breaker_budget_5_24.bats), reproduzidos aqui para o A5.25-4.
s25_a524_1() {
  s25_base p1p2
  ra_matrix "$CAND_ONLY"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\tc.py\nmodified\td.py\nmodified\te.py"
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$USAGE_LIMIT"
  export RA_SHAPE_LOOSE=1
}
s25_a524_5() {
  s25_base p1
  ra_matrix "$CAND_ONLY"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\tc_FAKE_SLOW.py\nmodified\td.py\nmodified\te.py"
  export KP_REVIEW_PHASED_DEADLINE_S=20 KP_REVIEW_PHASED_BUDGET_PCT=50
  export RA_SHAPE_LOOSE=1
}

# s25_hist_ok <n>: o histórico tem n linhas, cada uma só com os campos v, at, mode, repo, conclusive, reason,
# e nenhuma com texto do PR (título e caminhos do diff de teste).
s25_hist_ok() {
  python3 -I -c '
import json, sys
n = int(sys.argv[2])
lines = [l for l in open(sys.argv[1], encoding="utf-8").read().splitlines() if l.strip()]
assert len(lines) == n, (len(lines), lines)
for l in lines:
    row = json.loads(l)
    assert set(row) == {"v", "at", "mode", "repo", "conclusive", "reason"}, row
    assert row["v"] == 1 and isinstance(row["conclusive"], bool), row
    assert "Titulo-secreto" not in l and "zq_" not in l and ".py" not in l, l
' "$S25_HIST" "$1"
}

s25_count() { printf '%s\n' "$output" | LC_ALL=C grep -Ec -- "$1" || true; }
S25_CHRONIC_PREFIX='- autodiagnóstico: inconclusivo crônico: tier_blocked nas últimas 3 rodadas; causa provável: '

# --- A5.25-1: sinais em rodada limpa ------------------------------------------------------------------
a525_1() {
  s25_limpo
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
ids = {c["id"] for c in doc["claims"]}
s = doc["signals"]
assert len(s) == 2 and len(ids) == 2, (s, ids)
for x in s:
    assert x["source"] == "llm" and x["state"] == "validated" and x["id"] in ids, x
o = doc["outcome"]
assert o["conclusive"] is True and o["reason"] is None and o["reasons"] == [], o
'
}
@test "A5.25-1: rodada limpa: signals com 2 itens llm/validated ligados a claims[].id e outcome conclusivo, sem motivo" {
  verifica a525_1
}

# --- A5.25-2: rodada não conclusiva preserva os sinais -----------------------------------------------
a525_2() {
  s25_cortado
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc["counters"]["unverified"] == 2, doc["counters"]
ids = {c["id"] for c in doc["claims"]}
s = doc["signals"]
assert len(s) == 2 and {x["id"] for x in s} == ids, (s, ids)
for x in s:
    assert x["state"] == "not_evaluated" and x["reason"] == "budget_exhausted", x
u = doc["unanswered"]
assert len(u) == 2 and {x["target"] for x in u} == ids, (u, ids)
assert all(x["stage"] == "val" and x["reason"] == "budget_exhausted" for x in u), u
assert doc["outcome"]["reason"] == "budget_exhausted", doc["outcome"]
'
}
@test "A5.25-2: validação cortada pelo orçamento: os 2 sinais ficam not_evaluated/budget_exhausted, unanswered com as 2 validações" {
  verifica a525_2
}

# --- A5.25-3: motivo enumerado, escada bloqueada ------------------------------------------------------
a525_3() {
  s25_bloqueado
  ra_review_pr
  [ "$status" -eq 1 ]
  [ -f "$RA_REPORT" ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
o = doc["outcome"]
assert o["conclusive"] is False and o["reason"] == "tier_blocked", o
u = doc["unanswered"]
assert sorted(x["target"] for x in u) == ["zq_a.py", "zq_b.py", "zq_c.py", "zq_d.py", "zq_e.py"], u
assert all(x["reason"] == "breaker_open" for x in u), u
'
}
@test "A5.25-3: escada toda bloqueada: outcome não conclusivo com tier_blocked e 1 unanswered breaker_open por arquivo" {
  verifica a525_3
}

# --- A5.25-4: todo resultado tem motivo ---------------------------------------------------------------
a525_4() {
  local n=0 cenario
  for cenario in limpo cortado bloqueado a524_1 a524_5; do
    n=$((n + 1))
    "s25_$cenario"
    ra_review_pr
    [ -f "$RA_REPORT" ]
    ra_shape_check "$RA_REPORT"
    ra_json "$RA_REPORT" '
o = doc["outcome"]
assert isinstance(o["conclusive"], bool), o
assert o["conclusive"] == (o["reason"] is None), o
' || { echo "cenário $cenario sem outcome coerente" >&2; return 1; }
  done
  [ "$n" -eq 5 ]
}
@test "A5.25-4: em 5 cenários (limpo, cortado, bloqueado, A5.24-1 e A5.24-5) outcome existe e conclusive é false se e só se reason não é null" {
  verifica a525_4
}

# --- A5.25-5: inconclusivo crônico --------------------------------------------------------------------
a525_5() {
  local i codes=""
  for i in 1 2 3; do
    s25_bloqueado
    export KP_REVIEW_PHASED_HISTORY="$S25_HIST"
    : >"$FAKE_ACP_LOG"
    ra_review_pr
    codes="$codes $status"
    [ "$(python3 -I -c '
import json, os
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
print(sum(1 for r in rows if r["call"] == "prompt"))')" -eq 1 ]
    if [ "$i" -lt 3 ]; then
      [ "$(s25_count '^- autodiagnóstico: ')" -eq 0 ]
      ra_json "$RA_REPORT" 'assert "chronic" not in doc["outcome"], doc["outcome"]'
    else
      [ "$(printf '%s\n' "$output" | LC_ALL=C grep -c -F -- "$S25_CHRONIC_PREFIX")" -eq 1 ]
      [ "$(s25_count '^- autodiagnóstico: ')" -eq 1 ]
      ra_json "$RA_REPORT" 'assert doc["outcome"]["chronic"]["runs"] == 3, doc["outcome"]'
    fi
  done
  [ "$(printf '%s\n' $codes | sort -u | wc -l)" -eq 1 ]
  s25_hist_ok 3
}
@test "A5.25-5: 3 rodadas bloqueadas com o mesmo histórico: só a 3ª tem autodiagnóstico e chronic.runs=3, 1 prompt por rodada, histórico sem texto do PR" {
  verifica a525_5
}

# --- A5.25-6: sequência interrompida ------------------------------------------------------------------
a525_6() {
  local cenario
  for cenario in bloqueado bloqueado limpo bloqueado; do
    "s25_$cenario"
    export KP_REVIEW_PHASED_HISTORY="${BATS_TEST_TMPDIR}/hist.jsonl"
    ra_review_pr
  done
  # a última rodada é a bloqueada
  [ "$(s25_count '^- autodiagnóstico: ')" -eq 0 ]
  ra_json "$RA_REPORT" '
o = doc["outcome"]
assert o["reason"] == "tier_blocked" and "chronic" not in o, o
'
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
assert len(rows) == 4, rows
assert rows[2]["conclusive"] is True and [r["conclusive"] for r in rows] == [False, False, True, False], rows
' "${BATS_TEST_TMPDIR}/hist.jsonl"
}
@test "A5.25-6: bloqueada, bloqueada, limpa, bloqueada: a limpa interrompe a sequência e a última rodada não tem autodiagnóstico" {
  verifica a525_6
}

# --- A5.25-7: histórico desligado (controle) ----------------------------------------------------------
a525_7() {
  local i
  for i in 1 2 3; do
    s25_bloqueado
    export KP_REVIEW_PHASED_HISTORY=off
    ra_review_pr
    [ "$(s25_count '^- autodiagnóstico: ')" -eq 0 ]
    ra_json "$RA_REPORT" 'assert "chronic" not in doc.get("outcome", {}), doc.get("outcome")'
  done
  [ ! -e "$S25_HIST" ]
  [ "$(find "$HOME" -type f | wc -l)" -eq 0 ]
}
@test "A5.25-7 (controle, já passa): com KP_REVIEW_PHASED_HISTORY=off nenhuma das 3 rodadas dispara e nada é criado no HOME" {
  verifica a525_7
}
