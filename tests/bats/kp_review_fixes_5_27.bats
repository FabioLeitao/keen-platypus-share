#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.27 (#503): `status` e `unanswered[]` dizem a mesma coisa quando o consentimento
# e o orçamento se encontram, e as rodadas fechadas pelo tier-0 (`llm_not_run`) ou com o tier-0 ausente/sem licença
# nunca contam para o inconclusivo crônico. Especificação: docs/desenho/5.27.md, seção "Especificação para a
# aceitação do QA" (A5.27-n), e ADR-0022. Mesma PR de épico da 5.28 (tests/bats/kp_review_log_5_28.bats).
#
# Pendente = `pendente 5.27 "#503" corpo`. Quando a tarefa for implementada, o dev troca por `verifica corpo`
# (se continuar pendente e o corpo passar, o teste falha: XPASS estrito). Nenhum controle vira `verifica` aqui: os
# quatro casos têm uma parte vermelha hoje.
#
# Caixa-preta: só `bin/kp-review-phased --pr` como processo, o fake ACP, o `gh` stub, o `clojure` e o
# `kp-license-check-stub` dos stubs; lê o stdout, o código de saída, o `--json-out`, o log do fake e o histórico que
# o teste escolhe (KP_REVIEW_PHASED_HISTORY dentro de BATS_TEST_TMPDIR). Sem rede e sem sleep. Cenário comum em
# `review_log_helper.bash`. O tier-0 `monitor` com grounding completo é o do teste `tier-0 monitor closes without any
# harness call` (kp_review_phased.bats): KP_REVIEW_ROOT é o checkout do próprio KP, o gitleaks de teste só no PATH
# do teste e nenhuma chamada ao fake.
#
# Fora do que dá para testar de fora (testes de unidade do dev, D5.27-1..5): o `errno` do histórico, o `elapsed_s`
# do relatório de erro, o aviso fora de UNIX e a posição do último `:`.

load test_helper
load review_accept_helper
load review_log_helper

setup_file() { ra_setup_file; }

# --- cenários reaproveitados ---------------------------------------------------------------------------------------

S27_HIST_NAME="hist.jsonl"

# s27_hist: o histórico do teste (o mesmo arquivo em todas as rodadas do teste).
s27_hist() {
  S27_HIST="${BATS_TEST_TMPDIR}/${S27_HIST_NAME}"
  export KP_REVIEW_PHASED_HISTORY="$S27_HIST"
}

# O cenário A5.25-3 (escada bloqueada): p1 com `usage limit`, 5 arquivos de nomes únicos, só o `cand`.
s27_bloqueado() {
  lg_env p1
  LG_LOGARGS=()
  s27_hist
  export FAKE_ACP_FAIL_PROVIDER=p1 FAKE_ACP_FAIL_MESSAGE="$LG_USAGE_LIMIT"
  export KP_GH_STUB_FILES="modified\tzq_a.py\nmodified\tzq_b.py\nmodified\tzq_c.py\nmodified\tzq_d.py\nmodified\tzq_e.py"
  : >"$FAKE_ACP_LOG"
}

# O cenário do tier-0 `monitor` com grounding completo (A5.27-2): a rodada fecha em `tier0_only`, sem LLM.
s27_tier0only() {
  lg_env p1
  LG_LOGARGS=()
  s27_hist
  lg_t0 resolved
  lg_full
  : >"$FAKE_ACP_LOG"
}

s27_no_chronic_line() { [ "$(grep -Ec '^- autodiagnóstico: ' "$LG_OUT" || true)" -eq 0 ]; }

# s27_hist_py '<código python que usa `rows`, as linhas do histórico como objetos JSON>'.
s27_hist_py() {
  python3 -I -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    rows = [json.loads(l) for l in fh.read().split("\n") if l.strip()]
'"$1" "$S27_HIST"
}

# s27_hist_lines <n>: o histórico tem n linhas.
s27_hist_count() {
  [ "$(grep -c . "$S27_HIST")" -eq "$1" ] || { echo "histórico: $(grep -c . "$S27_HIST") linhas, esperava $1" >&2; return 1; }
}

# --- A5.27-1: status e unanswered concordam ------------------------------------------------------------------------
a527_1() {
  lg_env ext_p2
  export KP_REVIEW_PHASED_PROBE=0
  export KP_REVIEW_PHASED_DEADLINE_S=1 KP_REVIEW_PHASED_BUDGET_PCT=100
  LG_LOGARGS=()
  lg_pr
  [ "$LG_RC" -eq 1 ]
  [ -f "$RA_REPORT" ]
  if [ "$(lg_prompts)" -ne 0 ]; then
    echo "ambiente: o orçamento de 1 s não estava esgotado na 1ª checagem (o fake recebeu prompt); o caso não é do KP" >&2
    return 1
  fi
  ra_shape_check "$RA_REPORT"
  ra_json "$RA_REPORT" '
assert doc["status"] == "failed", doc["status"]
u = doc["unanswered"]
assert len(u) == 3 and all(x["reason"] == "budget_exhausted" for x in u), u
assert doc["outcome"]["reason"] == "budget_exhausted", doc["outcome"]
'
}
@test "A5.27-1: tier 1 externo sem consentimento e orçamento esgotado antes do tier 2: saída 1, status failed, 3 unanswered e outcome budget_exhausted, nenhum prompt" {
  verifica a527_1
}

# --- A5.27-2: tier0_only não dispara o crônico ---------------------------------------------------------------------
a527_2() {
  local i
  for i in 1 2 3; do
    s27_tier0only
    lg_pr_full
    [ "$LG_RC" -eq 0 ] || { echo "rodada $i: saída $LG_RC" >&2; return 1; }
    ra_json "$RA_REPORT" 'assert doc["status"] == "tier0_only", doc["status"]'
    [ "$(lg_prompts)" -eq 0 ]
    s27_no_chronic_line || { echo "rodada $i: autodiagnóstico no stdout" >&2; return 1; }
    ra_json "$RA_REPORT" 'assert "chronic" not in doc["outcome"], doc["outcome"]'
  done
  s27_hist_count 3
  s27_hist_py '
assert [r["reason"] for r in rows] == ["llm_not_run"] * 3, rows
assert all(r["conclusive"] is False for r in rows), rows
'
}
@test "A5.27-2: 3 rodadas tier0_only (monitor, grounding completo) com o mesmo histórico: nenhuma tem autodiagnóstico nem outcome.chronic e o histórico guarda as 3 linhas llm_not_run" {
  verifica a527_2
}

# --- A5.27-3: tier-0 sem licença não dispara o crônico -------------------------------------------------------------
a527_3() {
  local i
  for i in 1 2 3; do
    lg_clean_t0 unlicensed "${BATS_TEST_TMPDIR}/log-$i" "${BATS_TEST_TMPDIR}/report-$i.json"
    LG_LOGARGS=()
    s27_hist
    lg_pr
    [ "$LG_RC" -eq 0 ] || { echo "rodada $i: saída $LG_RC" >&2; return 1; }
    ra_json "$RA_REPORT" 'assert doc["outcome"]["conclusive"] is True, doc["outcome"]'
    s27_no_chronic_line || { echo "rodada $i: autodiagnóstico no stdout" >&2; return 1; }
    ra_json "$RA_REPORT" 'assert "chronic" not in doc["outcome"], doc["outcome"]'
    # a parte vermelha hoje: o estado do tier-0 sem licença dito no relatório (A5.28-11)
    ra_json "$RA_REPORT" 'assert doc["outcome"]["tier0"]["state"] == "unlicensed", doc["outcome"]'
  done
  s27_hist_count 3
  s27_hist_py '
assert all(r["conclusive"] is True for r in rows), rows
'
}
@test "A5.27-3: 3 rodadas limpas com o tier-0 sem licença (A5.28-11) e o mesmo histórico: 3 linhas conclusive true, sem outcome.chronic nem autodiagnóstico" {
  verifica a527_3
}

# --- A5.27-4: a sequência atravessa o llm_not_run ------------------------------------------------------------------
a527_4() {
  local i
  for i in 1 2; do
    s27_bloqueado
    lg_pr
    [ "$LG_RC" -eq 1 ]
    [ "$(lg_prompts)" -eq 1 ]
    ra_json "$RA_REPORT" 'assert doc["outcome"]["reason"] == "tier_blocked", doc["outcome"]'
  done
  s27_tier0only
  lg_pr_full
  [ "$LG_RC" -eq 0 ]
  ra_json "$RA_REPORT" 'assert doc["status"] == "tier0_only", doc["status"]'
  s27_bloqueado
  lg_pr
  [ "$LG_RC" -eq 1 ]
  [ "$(lg_prompts)" -eq 1 ]
  s27_hist_count 4
  ra_json "$RA_REPORT" '
c = doc["outcome"].get("chronic")
assert c is not None, doc["outcome"]
assert c["reason"] == "tier_blocked" and c["runs"] == 3, c
'
}
@test "A5.27-4: 2 rodadas bloqueadas, 1 tier0_only e 1 bloqueada no mesmo histórico: a última tem outcome.chronic tier_blocked com runs=3" {
  verifica a527_4
}
