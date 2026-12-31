#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.24 (#498): disjuntor por perfil, `usage limit has been reached` como erro
# permanente, sonda do tier 1, orçamento da rodada com `cobertura parcial` e tempo por tier no stdout.
# Especificação: docs/desenho/5.24.md, seção "Especificação para a aceitação do QA" (A5.24-n), e ADR-0021.
# Vai na mesma PR de épico da 5.25 (tests/bats/kp_review_signals_5_25.bats).
#
# Pendente = `pendente 5.24 "#498" corpo`. Quando a tarefa for implementada, o dev troca por `verifica corpo`
# (se continuar pendente e o corpo passar, o teste falha: XPASS estrito). Controle que já passa hoje e entra
# como `verifica`, nunca pendente: A5.24-6.
#
# Caixa-preta: só `bin/kp-review-phased --pr --diff-only` como processo, o fake ACP (`go/kp-acp/fakeagent`)
# e o `gh` stub; lê o stdout, o código de saída, o `--json-out` e o log do fake (FAKE_ACP_LOG). Sem rede, sem
# sleep: o único "tempo" é o do FAKE_SLOW (o fake espera 30 s e o cancelamento do ACP o corta), e um KP que
# não corta passa dos 30 s e reprova. Tudo vive em BATS_TEST_TMPDIR (HOME de teste, log do fake, relatório).
#
# Cenário comum (bk_env): matriz de um estágio por arquivo (`Stage CANDIDATES for {file}`), 5 arquivos no
# diff (a.py..e.py), perfis locais (127.0.0.1; o modelo `auto` é roteador externo, ADR-0019, por isso llama3 e
# qwen3), sem --allow-external-tier, KP_REVIEW_PHASED_PROBE=1 e
# KP_REVIEW_PHASED_BREAKER_N=3 (o setup comum desliga os dois). Sem alegações (NO_CLAIMS): os relatórios aqui
# podem não ter claims[] nem calls[], então o ra_shape_check roda com RA_SHAPE_LOOSE=1.
#
# Fora do que dá para testar de fora: a premissa de que o zero real devolve `usage limit has been reached`
# no transporte exec (D5.24-9, teste de unidade do dev) e o estado interno do disjuntor (D5.24-3): aqui só se
# vê o efeito, as chamadas que chegam ao fake.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

PROV_P1_P2='{"providers":[
  {"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true},
  {"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}'
PROV_P1='{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}'
CAND_MATRIX='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'
USAGE_LIMIT='rate limit error: The usage limit has been reached'

# bk_env <p1p2|p1> [arquivo3]: cenário comum. O 3º arquivo muda de nome nos casos de orçamento.
bk_env() {
  ra_env_pr acp
  case "$1" in
    p1p2) ra_providers "$PROV_P1_P2"; export KP_REVIEW_LADDER_PROFILES=p1,p2 ;;
    p1) ra_providers "$PROV_P1"; export KP_REVIEW_LADDER_PROFILES=p1 ;;
  esac
  ra_matrix "$CAND_MATRIX"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\t${2:-c.py}\nmodified\td.py\nmodified\te.py"
  export KP_REVIEW_PHASED_PROBE=1
  export KP_REVIEW_PHASED_BREAKER_N=3
  export RA_SHAPE_LOOSE=1
}

# bk_prompts <perfil> <probe|question|all>: quantos prompts desse perfil chegaram ao fake. A sonda é o prompt
# cuja primeira linha é `Responda só com a palavra OK.`; pergunta é o que traz `Stage CANDIDATES`.
bk_prompts() {
  python3 -I -c '
import json, os, sys
prov, kind = sys.argv[1], sys.argv[2]
PROBE = os.environb[b"BK_PROBE_LINE"].decode("utf-8")
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
rows = [r for r in rows if r["call"] == "prompt" and r.get("provider") == prov]
probe = [r for r in rows if r.get("first_line") == PROBE]
quest = [r for r in rows if "Stage CANDIDATES" in r.get("text", "")]
print({"probe": len(probe), "question": len(quest), "all": len(rows)}[kind])
' "$1" "$2"
}
export BK_PROBE_LINE='Responda só com a palavra OK.'

# bk_prompt_mentions <arquivo>: quantos prompts do fake (de qualquer perfil) trazem `Stage CANDIDATES for <arquivo>`.
bk_prompt_mentions() {
  python3 -I -c '
import json, os, sys
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
needle = "Stage CANDIDATES for " + sys.argv[1]
print(sum(1 for r in rows if r["call"] == "prompt" and needle in r.get("text", "")))
' "$1"
}

# bk_has_line <ERE>: o stdout (e stderr) tem uma linha inteira que casa; bk_count_line <ERE> conta as linhas.
bk_count_line() { printf '%s\n' "$output" | LC_ALL=C grep -Ec -- "$1" || true; }
bk_has_line() { [ "$(bk_count_line "$1")" -ge 1 ]; }

# bk_timed_review: ra_review_pr e a duração em segundos inteiros em $BK_SECS.
bk_timed_review() {
  local t0 t1
  t0="$(date +%s)"
  ra_review_pr "$@"
  t1="$(date +%s)"
  BK_SECS=$((t1 - t0))
}

# --- A5.24-1: tier 1 bloqueado (aceite da issue) ----------------------------------------------------
a524_1() {
  bk_env p1p2
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$USAGE_LIMIT"
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["status"] == "ok", doc["status"]'
  [ "$(bk_prompts p1 all)" -eq 1 ]
  [ "$(bk_prompts p1 probe)" -eq 1 ]
  [ "$(bk_prompts p2 question)" -eq 5 ]
  bk_has_line '^- reserva usada: p2$'
  [ "$(bk_count_line '^- tier p1: 1 chamada\(s\), 0 ok.*disjuntor aberto \(usage_limit\)$')" -eq 1 ]
}
@test "A5.24-1: tier 1 com usage limit: 1 chamada a p1 (a sonda), 5 perguntas em p2, reserva usada e disjuntor no stdout" {
  verifica a524_1
}

# --- A5.24-2: sem sonda -----------------------------------------------------------------------------
a524_2() {
  bk_env p1p2
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$USAGE_LIMIT" KP_REVIEW_PHASED_PROBE=0
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  [ "$(bk_prompts p1 all)" -eq 1 ]
  [ "$(bk_prompts p1 probe)" -eq 0 ]
  [ "$(bk_prompts p1 question)" -eq 1 ]
  [ "$(bk_prompts p2 question)" -eq 5 ]
}
@test "A5.24-2: com a sonda desligada, p1 recebe só a 1ª pergunta e as 5 perguntas vão a p2" {
  verifica a524_2
}

# --- A5.24-3: falha transitória repetida abre o disjuntor depois de N ---------------------------------
a524_3() {
  bk_env p1p2
  export FAKE_ACP_FAIL_PROVIDER=p1 KP_REVIEW_PHASED_BREAKER_N=2
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  [ "$(bk_prompts p1 all)" -eq 2 ]
  [ "$(bk_prompts p1 probe)" -eq 1 ]
  [ "$(bk_prompts p1 question)" -eq 1 ]
  [ "$(bk_prompts p2 question)" -eq 5 ]
  bk_has_line 'disjuntor aberto \(harness_error\)'
}
@test "A5.24-3: falha genérica de p1 com N=2: 2 chamadas a p1 (sonda e 1 pergunta), as 5 perguntas em p2" {
  verifica a524_3
}

# --- A5.24-4: escada toda bloqueada -------------------------------------------------------------------
a524_4() {
  bk_env p1
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$USAGE_LIMIT"
  bk_timed_review
  [ "$status" -eq 1 ]
  [ -f "$RA_REPORT" ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "failed", doc["status"]
u = doc["unanswered"]
assert len(u) == 5 and all(x["reason"] == "breaker_open" for x in u), u
'
  [ "$(bk_prompts p1 all)" -eq 1 ]
  [ "$(bk_prompts p1 probe)" -eq 1 ]
  [ "$BK_SECS" -lt 20 ]
}
@test "A5.24-4: escada só com p1 bloqueado: saída 1, status failed, relatório, 1 chamada (a sonda), 5 unanswered breaker_open, < 20 s" {
  verifica a524_4
}

# --- A5.24-5: orçamento da rodada (aceite da issue) ---------------------------------------------------
a524_5() {
  bk_env p1 c_FAKE_SLOW.py
  export KP_REVIEW_PHASED_DEADLINE_S=20 KP_REVIEW_PHASED_BUDGET_PCT=50
  bk_timed_review
  [ "$status" -eq 0 ]
  [ -f "$RA_REPORT" ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["status"] == "partial", doc["status"]'
  [ "$BK_SECS" -lt 25 ]
  [ "$(bk_count_line '^- cobertura parcial: 3 pergunta\(s\) sem resposta \(budget_exhausted=3\)$')" -eq 1 ]
  [ "$(bk_count_line '^- orçamento: .*esgotado$')" -eq 1 ]
  # keen-platypus#553: quem gastou o prazo, sem o nome do arquivo
  [ "$(bk_count_line '^- maior gasto do prazo: perfil p1, [a-z_-]+, chamada 4 de 4, [0-9]+s \(budget_exhausted\)$')" -eq 1 ]
  ra_json "$RA_REPORT" '
t = doc["budget"]["top_call"]
assert (t["profile"], t["call"], t["calls"], t["outcome"]) == ("p1", 4, 4, "budget_exhausted"), t
assert "FAKE_SLOW" not in str(t), t'
  # as perguntas do 4º e do 5º arquivo não chegaram ao fake; as dos 3 primeiros sim
  [ "$(bk_prompt_mentions d.py)" -eq 0 ]
  [ "$(bk_prompt_mentions e.py)" -eq 0 ]
  [ "$(bk_prompt_mentions a.py)" -eq 1 ]
  [ "$(bk_prompt_mentions c_FAKE_SLOW.py)" -eq 1 ]
}
@test "A5.24-5: orçamento de 10 s com o 3º arquivo lento: partial, < 25 s, cobertura parcial (budget_exhausted=3), 4º e 5º sem chamada" {
  verifica a524_5
}

# --- A5.24-6: controle sem orçamento ------------------------------------------------------------------
a524_6() {
  bk_env p1
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["status"] == "ok", doc["status"]'
  [ "$(bk_count_line '^- orçamento: ')" -eq 0 ]
  [ "$(bk_count_line '^- cobertura parcial: ')" -eq 0 ]
}
@test "A5.24-6 (controle, já passa): sem teto do chamador e sem arquivo lento, status ok e nenhuma linha de orçamento nem de cobertura parcial" {
  verifica a524_6
}

# --- A5.24-7: tempo por tier --------------------------------------------------------------------------
a524_7() {
  bk_env p1
  ra_review_pr
  [ "$status" -eq 0 ]
  [ "$(bk_count_line '^- tier p1: 6 chamada\(s\), 6 ok, ')" -eq 1 ]
}
@test "A5.24-7: o stdout tem uma linha '- tier p1: 6 chamada(s), 6 ok, <s>s' (5 perguntas e a sonda)" {
  verifica a524_7
}
