#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.44 (#530): com orçamento ligado, uma chamada a um perfil EXTERNO (a sonda
# ou uma pergunta) tem um teto próprio; a pergunta cortada ganha uma nova tentativa no mesmo perfil (a sonda
# não), depois passa ao próximo tier ou fica sem resposta com o motivo `call_capped`, e as outras continuam
# tendo tempo. Especificação: docs/desenho/5.44.md (revisão 26c883bb), seção "Especificação para a aceitação
# do QA" (A5.44-n), contratos 1 a 4.
# Vai na PR de épico da 5.44 (branch epic/kp-5.44-teto-chamada).
#
# Pendente = `pendente 5.44 "#530" corpo`. Quando a tarefa for implementada, o dev troca por `verifica corpo`
# (se continuar pendente e o corpo passar, o teste falha: XPASS estrito). Controles que já passam hoje (com o
# fake desta tarefa) e entram como `verifica`, nunca pendente: A5.44-4 e A5.44-6.
#
# Caixa-preta: só `bin/kp-review-phased --pr --diff-only` como processo, o fake ACP (`go/kp-acp/fakeagent`) e o
# `gh` stub; lê o stdout, o código de saída, o `--json-out` e o log do fake (FAKE_ACP_LOG). Sem rede, sem sleep
# no teste e sem asserção sobre o relógio da rodada: os casos discriminam pelos prompts que chegam ao fake e
# pelos motivos do relatório. O único tempo é a espera do fake (FAKE_SLOW / FAKE_ACP_SLOW_PROMPTS), que o
# cancelamento do ACP corta. Um KP sem teto deixa a chamada lenta consumir o orçamento, e as seguintes saem
# `budget_exhausted` sem chegar ao fake.
#
# Cenário comum (cc_env): matriz de um estágio por arquivo (`Stage CANDIDATES for {file}`), 5 arquivos no diff
# (a.py..e.py), NO_CLAIMS, orçamento de 24 s (DEADLINE_S=24, BUDGET_PCT=100: teto de pergunta 6 s, teto da sonda
# 2 s), as duas variáveis de teto ausentes, sonda desligada (setup comum). Perfil x1 = 127.0.0.1 com modelo
# `auto`: roteador externo (ADR-0019), por isso --allow-external-tier. Perfis p1/p2 = locais.
#
# Fora do que dá para testar de fora: a premissa de que o zero real atende a pergunta seguinte a um
# session/cancel (D5.44-0 cobre o fake; o zero real é conferido numa rodada de campo).

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

CC_X1='{"providers":[{"name":"x1","baseUrl":"http://127.0.0.1:8091/v1","model":"auto","active":true}]}'
CC_X1_P2='{"providers":[
  {"name":"x1","baseUrl":"http://127.0.0.1:8091/v1","model":"auto","active":true},
  {"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}'
CC_P1='{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}'
CC_CAND_MATRIX='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'
CC_CAND_VAL_SLOW='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"},
  {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc} FAKE_SLOW"}]}'
CC_CAP_LINE='- teto por chamada: '
CC_RETRY='nova tentativa no mesmo perfil'
export CC_PROBE_LINE='Responda só com a palavra OK.'

# cc_env <x1|x1p2|p1>: cenário comum.
cc_env() {
  ra_env_pr acp
  unset KP_REVIEW_PHASED_CALL_CAP_PCT KP_REVIEW_PHASED_PROBE_CAP_PCT KP_REVIEW_PHASED_TIMEOUT \
    FAKE_ACP_SLOW_PROMPTS FAKE_ACP_SLOW_PROVIDER FAKE_ACP_SLOW_S
  # O padrão do produto agora é 100 (teto desligado); 25 é o valor de teste do mecanismo do teto.
  # Os testes que precisam de outro valor (10, 50, 100) o exportam depois do cc_env.
  export KP_REVIEW_PHASED_CALL_CAP_PCT=25
  case "$1" in
    x1) ra_providers "$CC_X1"; export KP_REVIEW_LADDER_PROFILES=x1 ;;
    x1p2) ra_providers "$CC_X1_P2"; export KP_REVIEW_LADDER_PROFILES=x1,p2 ;;
    p1) ra_providers "$CC_P1"; export KP_REVIEW_LADDER_PROFILES=p1 ;;
  esac
  ra_matrix "$CC_CAND_MATRIX"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\tc.py\nmodified\td.py\nmodified\te.py"
  export KP_REVIEW_PHASED_DEADLINE_S=24 KP_REVIEW_PHASED_BUDGET_PCT=100
  export RA_SHAPE_LOOSE=1
}

# cc_review [args...]: a rodada, seguida do diagnóstico (só aparece quando o teste falha ou com
# KP_ACCEPT_VERBOSE=1 num pendente).
cc_review() {
  ra_review_pr "$@"
  echo "diag: saída=$status"
  printf '%s\n' "$output" | LC_ALL=C grep -E '^(- (cobertura parcial|orçamento|teto por chamada|reserva usada)|  - .*(falhou|cortada|pulado))' || true
  [ -f "$RA_REPORT" ] || { echo "sem relatório; saída do KP:"; printf '%s\n' "$output" | tail -n 30; return 1; }
  ra_json "$RA_REPORT" '
print("diag: status=%s unanswered=%s" % (doc["status"], [(u.get("stage"), u.get("target"), u.get("reason")) for u in doc.get("unanswered", [])]))
print("diag: budget=%s probe=%s outcome=%s" % (doc.get("budget"), doc.get("probe"), doc.get("outcome")))
'
  echo "diag: prompts x1=$(cc_prompts x1 '') p1=$(cc_prompts p1 '') p2=$(cc_prompts p2 '')"
}

# cc_prompts <perfil> <trecho...>: quantos prompts desse perfil chegaram ao fake contendo TODOS os trechos
# (trecho vazio casa com qualquer um).
cc_prompts() {
  python3 -I -c '
import json, os, sys
prov = sys.argv[1]
needles = [os.fsencode(a).decode("utf-8") for a in sys.argv[2:]]
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
print(sum(1 for r in rows if r["call"] == "prompt" and r.get("provider") == prov
          and all(n in r.get("text", "") for n in needles)))
' "$@"
}

# cc_probes <perfil>: quantos prompts de sonda chegaram a esse perfil (a primeira linha é a da sonda).
cc_probes() {
  python3 -I -c '
import json, os, sys
line = os.environb[b"CC_PROBE_LINE"].decode("utf-8")
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
print(sum(1 for r in rows if r["call"] == "prompt" and r.get("provider") == sys.argv[1] and r.get("first_line") == line))
' "$1"
}

# cc_eq <rótulo> <obtido> <esperado>
cc_eq() {
  [ "$2" = "$3" ] || { echo "$1: obtido '$2', esperado '$3'"; return 1; }
}

# cc_lines <texto fixo>: quantas linhas do stdout são exatamente o texto; cc_lines_containing: quantas o contêm.
cc_lines() { printf '%s\n' "$output" | LC_ALL=C grep -Fxc -- "$1" || true; }
cc_lines_containing() { printf '%s\n' "$output" | LC_ALL=C grep -Fc -- "$1" || true; }

# cc_has_log <trecho>: a linha de log `  - <trecho>` existe (o log sai mais de uma vez na saída combinada).
cc_has_log() {
  [ "$(cc_lines_containing "  - $1")" -ge 1 ] || { echo "falta a linha de log '  - $1'"; return 1; }
}

# cc_no_retry: nenhuma linha anuncia uma nova tentativa.
cc_no_retry() { cc_eq "linhas com '$CC_RETRY'" "$(cc_lines_containing "$CC_RETRY")" 0; }

# cc_questions <perfil> <n de a.py> <n de cada um de b.py..e.py>: prompts de pergunta por arquivo nesse perfil.
cc_questions() {
  local f
  cc_eq "prompts de a.py em $1" "$(cc_prompts "$1" 'Stage CANDIDATES for a.py')" "$2"
  for f in b c d e; do
    cc_eq "prompts de $f.py em $1" "$(cc_prompts "$1" "Stage CANDIDATES for $f.py")" "$3"
  done
}

# cc_cap_line <k> <r>: a linha do teto, uma vez, logo depois da linha do orçamento (tetos padrão: 6 s e 2 s).
cc_cap_line() {
  local line="${CC_CAP_LINE}$1 chamada(s) cortada(s), $2 repetida(s) (perfil externo 6s, sonda 2s)"
  cc_eq "linha do teto" "$(cc_lines "$line")" 1
  cc_after_budget_line "$line"
}

# cc_after_budget_line <linha>: a linha aparece logo depois da linha `- orçamento: ...` (contrato 4).
cc_after_budget_line() {
  local next
  next="$(printf '%s\n' "$output" | LC_ALL=C grep -F -A1 -- '- orçamento: ' | LC_ALL=C grep -Fxc -- "$1" || true)"
  cc_eq "linha logo depois de '- orçamento: ' ($1)" "$next" 1
}

# --- A5.44-1: a pergunta cortada é repetida uma vez, e a repetição responde (aceite 1 da issue) -----------
a544_1() {
  cc_env x1
  export FAKE_ACP_SLOW_PROMPTS=1
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  # 6 prompts de pergunta: a.py duas vezes (a cortada e a repetição), os outros uma
  cc_eq "prompts de pergunta em x1" "$(cc_prompts x1 'Stage CANDIDATES')" 6
  cc_questions x1 2 1
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc.get("unanswered", []) == [], doc["unanswered"]
assert "budget_exhausted" not in doc["outcome"]["reasons"], doc["outcome"]
b = doc["budget"]
got = tuple(b.get(k) for k in ("capped_calls", "retried_calls", "call_cap_s", "probe_cap_s"))
assert got == (1, 1, 6, 2), b
'
  cc_has_log "cand a.py tier 1 x1: cortada pelo teto por chamada (6s); $CC_RETRY (2 de 2)"
  cc_cap_line 1 1
  cc_eq "linhas de cobertura parcial" "$(cc_lines_containing '- cobertura parcial: ')" 0
  ra_validate "$RA_REPORT"
}
@test "A5.44-1: pergunta de a.py cortada em 6 s e repetida no mesmo perfil: a 2ª tentativa responde, status ok, nada sem resposta" {
  verifica a544_1
}

# --- A5.44-2: o mesmo para a sonda (aceite 2 da issue) -------------------------------------------------
a544_2() {
  cc_env x1
  export KP_REVIEW_PHASED_PROBE=1 FAKE_ACP_SLOW_PROMPTS=1
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  cc_eq "prompts de sonda em x1" "$(cc_probes x1)" 1
  cc_eq "prompts de pergunta em x1" "$(cc_prompts x1 'Stage CANDIDATES')" 5
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc.get("unanswered", []) == [], doc["unanswered"]
p = doc["probe"]
assert (p["result"], p["class"]) == ("failed", "timeout"), p
b = doc["budget"]
assert (b.get("capped_calls"), b.get("retried_calls")) == (1, 0), b
'
  cc_eq "linhas de cobertura parcial" "$(cc_lines_containing '- cobertura parcial: ')" 0
  cc_has_log 'sonda tier 1 x1: cortada pelo teto por chamada (2s)'
  cc_no_retry
  cc_eq "linha do teto" \
    "$(cc_lines "${CC_CAP_LINE}1 chamada(s) cortada(s), 0 repetida(s) (perfil externo 6s, sonda 2s)")" 1
  ra_validate "$RA_REPORT"
}
@test "A5.44-2: sonda que não responde é cortada em 2 s sem nova tentativa: 5 perguntas respondidas, probe failed/timeout" {
  verifica a544_2
}

# --- A5.44-3: alegação com a validação cortada continua sem veredito ------------------------------------
a544_3() {
  cc_env x1
  ra_matrix "$CC_CAND_VAL_SLOW"
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py"
  export FAKE_ACP_CLAIMS='CLAIM|a.py:1|MEDIUM|problema plantado'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|a.py:1|confirmado'
  # teto de 2 s: as 4 tentativas (2 por validação) cabem no orçamento de 24 s
  export KP_REVIEW_PHASED_CALL_CAP_PCT=10
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  # o FAKE_SLOW sobrevive à redação de egress: cada validação chega 2 vezes ao fake (a cortada e a repetição)
  cc_eq "validações com FAKE_SLOW em x1" "$(cc_prompts x1 'Stage VALIDATE' 'FAKE_SLOW')" 4
  cc_eq "validações de a.py em x1" "$(cc_prompts x1 'Stage VALIDATE a.py:1')" 4
  ra_json "$RA_REPORT" '
ids = {c["id"] for c in doc["claims"]}
assert len(ids) == 2, doc["claims"]
assert all(c["verdict"] != "CONFIRMED" for c in doc["claims"]), doc["claims"]
assert doc["counters"]["unverified"] == 2 and doc["counters"]["confirmed"] == 0, doc["counters"]
s = doc["signals"]
assert len(s) == 2 and {x["id"] for x in s} == ids, (s, ids)
assert all((x["state"], x.get("reason")) == ("not_evaluated", "call_capped") for x in s), s
u = doc["unanswered"]
assert len(u) == 2 and {x["target"] for x in u} == ids, (u, ids)
assert all((x["stage"], x["reason"]) == ("val", "call_capped") for x in u), u
o = doc["outcome"]
assert o["conclusive"] is False and "budget_exhausted" in o["reasons"], o
b = doc["budget"]
assert tuple(b.get(k) for k in ("call_cap_s", "capped_calls", "retried_calls")) == (2, 4, 2), b
'
  ra_validate "$RA_REPORT"
}
@test "A5.44-3: validações cortadas nas duas tentativas: os 2 sinais not_evaluated/call_capped, nenhum veredito confirmado e rodada não conclusiva" {
  verifica a544_3
}

# --- A5.44-4: o tier local frio não tem teto (controle) -------------------------------------------------
a544_4() {
  local f
  cc_env p1
  export KP_REVIEW_PHASED_PROBE=1 FAKE_ACP_SLOW_PROMPTS=1 FAKE_ACP_SLOW_S=8
  cc_review
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  cc_eq "prompts de sonda em p1" "$(cc_probes p1)" 1
  cc_eq "prompts de pergunta em p1" "$(cc_prompts p1 'Stage CANDIDATES')" 5
  for f in a b c d e; do
    cc_eq "prompts de $f.py em p1" "$(cc_prompts p1 "Stage CANDIDATES for $f.py")" 1
  done
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc.get("unanswered", []) == [], doc["unanswered"]
p = doc["probe"]
assert p["result"] == "ok" and p["secs"] >= 7, p
'
  cc_eq "linhas do teto" "$(cc_lines_containing "$CC_CAP_LINE")" 0
}
@test "A5.44-4 (controle, já passa): sonda local fria de 8 s não é cortada: probe ok, 5 perguntas respondidas, sem linha de teto" {
  verifica a544_4
}

# --- A5.44-5: depois das duas tentativas cortadas, a reserva -------------------------------------------
a544_5() {
  cc_env x1p2
  export FAKE_ACP_SLOW_PROVIDER=x1 FAKE_ACP_SLOW_PROMPTS=1,2
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  cc_questions x1 2 1
  cc_questions p2 1 0
  ra_json "$RA_REPORT" '
assert doc["status"] == "ok", doc["status"]
assert doc.get("unanswered", []) == [], doc["unanswered"]
b = doc["budget"]
assert (b.get("capped_calls"), b.get("retried_calls")) == (2, 1), b
'
  cc_eq "linha da reserva" "$(cc_lines '- reserva usada: p2')" 1
  cc_has_log 'cand a.py tier 1 x1: cortada pelo teto por chamada (6s)'
  ra_validate "$RA_REPORT"
}
@test "A5.44-5: pergunta cortada duas vezes em x1 vai uma vez à reserva p2; as outras 4 só a x1; status ok" {
  verifica a544_5
}

# --- A5.44-6: teto desligado (CALL_CAP_PCT=100) é o comportamento anterior (controle) --------------------
# Saída 1 e `failed`, como o sistema de hoje (desenho 41a6461d): com o teto desligado, a 1ª pergunta travada
# consome o orçamento inteiro de 12 s e as 5 perguntas saem `budget_exhausted`.
a544_6() {
  cc_env x1
  export FAKE_ACP_SLOW_PROMPTS=1 KP_REVIEW_PHASED_CALL_CAP_PCT=100 KP_REVIEW_PHASED_DEADLINE_S=12
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 1
  ra_shape_check "$RA_REPORT"
  # sem corte pelo teto não há nova tentativa
  cc_eq "prompts de a.py em x1" "$(cc_prompts x1 'Stage CANDIDATES for a.py')" 1
  ra_json "$RA_REPORT" '
assert doc["status"] == "failed", doc["status"]
reasons = [x["reason"] for x in doc["unanswered"]]
assert "call_capped" not in reasons, reasons
assert "budget_exhausted" in reasons, reasons
'
  cc_eq "linhas do teto" "$(cc_lines_containing "$CC_CAP_LINE")" 0
}
@test "A5.44-6 (controle, já passa): com CALL_CAP_PCT=100 e orçamento de 12 s, sem call_capped, com budget_exhausted e sem linha de teto" {
  verifica a544_6
}

# --- A5.44-6b: o padrão do produto (sem a variável) é 100: o teto está desligado --------------------------
a544_6b() {
  cc_env x1
  unset KP_REVIEW_PHASED_CALL_CAP_PCT
  export FAKE_ACP_SLOW_PROMPTS=1 KP_REVIEW_PHASED_DEADLINE_S=12
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 1
  ra_shape_check "$RA_REPORT"
  cc_eq "prompts de a.py em x1" "$(cc_prompts x1 'Stage CANDIDATES for a.py')" 1
  ra_json "$RA_REPORT" '
assert doc["status"] == "failed", doc["status"]
reasons = [x["reason"] for x in doc["unanswered"]]
assert "call_capped" not in reasons, reasons
assert "budget_exhausted" in reasons, reasons
'
  cc_eq "linhas do teto" "$(cc_lines_containing "$CC_CAP_LINE")" 0
}
@test "A5.44-6b (padrão 100): sem CALL_CAP_PCT definida nenhuma chamada é cortada pelo teto" {
  verifica a544_6b
}

# --- A5.44-7: as duas tentativas cortadas deixam a pergunta sem resposta, e nunca há uma 3ª ------------
a544_7() {
  cc_env x1
  export FAKE_ACP_SLOW_PROMPTS=1,2
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  cc_eq "prompts de pergunta em x1" "$(cc_prompts x1 'Stage CANDIDATES')" 6
  cc_questions x1 2 1
  ra_json "$RA_REPORT" '
assert doc["status"] == "partial", doc["status"]
u = doc["unanswered"]
assert [(x["target"], x["reason"]) for x in u] == [("a.py", "call_capped")], u
o = doc["outcome"]
assert o["conclusive"] is False and "budget_exhausted" in o["reasons"], o
b = doc["budget"]
assert (b.get("capped_calls"), b.get("retried_calls")) == (2, 1), b
'
  cc_eq "linha de cobertura parcial" \
    "$(cc_lines '- cobertura parcial: 1 pergunta(s) sem resposta (call_capped=1)')" 1
  cc_cap_line 2 1
  ra_validate "$RA_REPORT"
}
@test "A5.44-7: as duas tentativas de a.py cortadas: sem 3ª, unanswered call_capped, não conclusivo e as outras 4 respondidas" {
  verifica a544_7
}

# --- A5.44-8: restante menor ou igual ao teto: sem nova tentativa --------------------------------------
a544_8() {
  cc_env x1
  export FAKE_ACP_SLOW_PROMPTS=1 KP_REVIEW_PHASED_CALL_CAP_PCT=50
  cc_review --allow-external-tier
  cc_eq "saída" "$status" 0
  ra_shape_check "$RA_REPORT"
  cc_eq "prompts de pergunta em x1" "$(cc_prompts x1 'Stage CANDIDATES')" 5
  cc_questions x1 1 1
  ra_json "$RA_REPORT" '
assert doc["status"] == "partial", doc["status"]
u = doc["unanswered"]
assert [(x["target"], x["reason"]) for x in u] == [("a.py", "call_capped")], u
b = doc["budget"]
assert tuple(b.get(k) for k in ("call_cap_s", "capped_calls", "retried_calls")) == (12, 1, 0), b
'
  cc_has_log 'cand a.py tier 1 x1: cortada pelo teto por chamada (12s)'
  cc_no_retry
}
@test "A5.44-8: teto de 12 s num orçamento de 24 s: depois do corte não sobra um teto inteiro, sem nova tentativa, call_capped" {
  verifica a544_8
}
