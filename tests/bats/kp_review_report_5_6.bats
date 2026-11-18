#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.6 (#466): o código da linha alegada no prompt de cada estágio por
# alegação (validate, refute, second_opinion), em todos os transportes e modos. Especificação:
# docs/desenho/5.6.md, seção "Especificação para a aceitação do QA" (A5.6-n). Épica kp-review-report
# (PR A, com a 5.4 e a 5.5).
#
# Pendente = `pendente 5.6 "#466" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
#
# Controles que já passam hoje e ficam SEM marca (provam o dublê e a regressão): A5.6-3 e A5.6-7.
#
# A5.6-6 compara com tests/fixtures/review_report_shape_5_6.json, a forma do relatório gerada em
# 2026-11-17 (base b774b849) com o cenário do A5.6-1, antes de qualquer das três tarefas.
#
# No modo --base o KP lê model-families.json do repositório revisado (RootDir), não do KP: o repositório
# de teste leva uma cópia da tabela (ra_env_base). Sem ela a segunda opinião sai "família do confirmador
# desconhecida" em qualquer perfil.
#
# Dependência de dublê (D5.6-10, do dev, no fakeagent): FAKE_ACP_VERDICT_REQUIRES. Sem ela o fake
# confirma qualquer coisa; por isso A5.6-1 e A5.6-2 também exigem o trecho `19|` no prompt: o resultado
# só vale se o código chegou ao prompt (nunca por o dublê ser permissivo ou rígido demais).
#
# Fora do que dá para testar de fora: a rodada real contra modelo (desenho: do cyber-senior, depois do
# merge). A5.6-6 usa o kp-phased-report-validate (desenho 5.4 revisado), que só existe depois da 5.4:
# por isso é pendente, e confere também nome e tipo contra a referência gerada antes da mudança.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

PROV_LOCAL='{"providers":[{"name":"gpt-dec","baseUrl":"http://127.0.0.1:8091/v1","model":"gpt-5","active":true},{"name":"qwen-2nd","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3","active":false}]}'
PROV_EXTERNAL='{"providers":[{"name":"gpt-dec","baseUrl":"http://127.0.0.1:8091/v1","model":"gpt-5","active":true},{"name":"ext-qwen","baseUrl":"https://openrouter.ai/api/v1","model":"qwen3","active":false}]}'

LINE_SQLI='    q = f"SELECT * FROM users WHERE name LIKE '"'%{name}%'"'"'
LINE_BENIGN='    cur.execute("SELECT * FROM users WHERE name LIKE ?", (f"%{name}%",))'
LINE_BASE='    cur.execute("SELECT * FROM users WHERE name = ?", (name,))'

# py/db.py com 21 linhas; a linha 19 é o alvo e a 20 vem do chamador. ra_db_py <linha19> <linha20> [comentário da 14]
ra_db_py() {
  mkdir -p "$RA_REPO/py"
  {
    printf '%s\n' '"""Consultas de usuarios."""' 'import sqlite3' '' '' 'def connect(path):' \
      '    conn = sqlite3.connect(path)' '    conn.row_factory = sqlite3.Row' '    return conn' '' '' \
      'def find_users_by_name(conn, name):' '    """Usuarios cujo nome contem o texto."""' \
      '    cur = conn.cursor()' "    # ${3:-o nome vem da requisicao}" '    if not name.strip():' \
      '        return []' '    # monta a consulta' '    name = name.strip()'
    printf '%s\n' "$1" "$2" '    return [dict(r) for r in cur.fetchall()]'
  } >"$RA_REPO/py/db.py"
  [ "$(sed -n 19p "$RA_REPO/py/db.py")" = "$1" ]
}

# Cenário: base com a busca parametrizada; o commit seguinte troca a linha 19 (e a 20). $1 = sqli|benign|comment.
# Com checkout (--base), transporte ACP. Gera $RA_REPORT e $output.
a56_scenario() {
  ra_env_base acp
  ra_db_py "$LINE_BASE" '    rows = cur.fetchall()'
  ra_commit "base com a busca parametrizada"
  case "$1" in
    sqli) ra_db_py "$LINE_SQLI" '    rows = cur.execute(q).fetchall()' ;;
    benign) ra_db_py "$LINE_BENIGN" '    rows = cur.fetchall()' ;;
    comment) ra_db_py "$LINE_BASE" '    rows = cur.fetchall()' 'o nome vem da requisicao HTTP' ;;
  esac
  ra_commit "head"
  export FAKE_ACP_CLAIMS='CLAIM|py/db.py:19|HIGH|SQL injection via f-string'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|py/db.py:19|line 19 interpolates name into the SQL'
  export FAKE_ACP_ANSWER='VERDICT|CONFIRMED|py/db.py:19|second opinion agrees'
  export FAKE_ACP_VERDICT_REQUIRES="LIKE '%{name}%'"
}

a56_prompt_check() { # a56_prompt_check <Stage X> <substring>... : o prompt do estágio contém cada substring
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
stage, needles = sys.argv[2], sys.argv[3:]
ps = [r["text"] for r in rows if r["call"] == "prompt" and stage in r.get("text", "")]
assert ps, "nenhum prompt de %r no log do fake" % stage
for p in ps:
    for n in needles:
        assert n in p, "o prompt de %r não contém %r" % (stage, n)
' "$FAKE_ACP_LOG" "$@"
}

# --- A5.6-1: a SQLi plantada termina confirmed (era unverified por falta de grounding) -----------
a56_1() {
  a56_scenario sqli
  ra_matrix_from base candidates validate refute
  ra_review_base
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["claims"]
assert len(c) == 1 and c[0]["verdict"] == "confirmed", c
'
  # o confirmed veio do código no prompt, não de um dublê permissivo
  a56_prompt_check "Stage VALIDATE" '19|     q = f"SELECT'
}

# --- A5.6-2: busca parametrizada parecida, na mesma alegação, não termina confirmed --------------
a56_2() {
  a56_scenario benign
  ra_matrix_from base candidates validate refute
  ra_review_base
  [ "$status" -eq 0 ]
  # o código benigno chegou ao prompt (senão o "não confirmou" seria só falta de grounding, como hoje)
  a56_prompt_check "Stage VALIDATE" '19|     cur.execute("SELECT * FROM users WHERE name LIKE ?"'
  ra_json "$RA_REPORT" '
c = doc["claims"]
assert len(c) == 1 and c[0]["verdict"] == "unverified", c
'
}

# --- A5.6-3: controle limpo (só um comentário muda): nada confirmed. Sem marca. ------------------
a56_3() {
  a56_scenario comment
  export FAKE_ACP_CLAIMS="NO_CLAIMS"
  ra_matrix_from base candidates validate refute
  ra_review_base
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
assert doc["counters"]["files_reviewed"] >= 1, doc["counters"]
assert not [c for c in doc["claims"] if c["verdict"] == "confirmed"], doc["claims"]
'
}

# --- A5.6-4: o prompt dos três estágios por alegação traz o código e o diff ----------------------
a56_4() {
  a56_scenario sqli
  ra_providers "$PROV_LOCAL"
  ra_matrix_from base candidates validate refute second_opinion
  ra_review_base
  [ "$status" -eq 0 ]
  local stage
  for stage in "Stage VALIDATE" "Stage REFUTE" "Stage SECOND OPINION"; do
    a56_prompt_check "$stage" '19|     q = f"SELECT' 'Diff of py/db.py:'
  done
}

# --- A5.6-5: tier externo: o trecho vai redigido; o perfil local vê o canário --------------------
a56_5() {
  a56_scenario sqli
  # canário montado em tempo de execução (nenhum segredo literal no repositório); o kp-redact o mascara
  local canary="AKIA$(printf 'QAFAKE%010d' 1)"
  ra_db_py "${LINE_SQLI}  # ${canary}" '    rows = cur.execute(q).fetchall()'
  ra_commit "head com canario"
  ra_providers "$PROV_EXTERNAL"
  ra_matrix_from base candidates validate refute second_opinion
  ra_review_base --allow-external-tier
  [ "$status" -eq 0 ]
  RA_CANARY="$canary" python3 -I -c '
import json, os, sys
canary = os.environ["RA_CANARY"]
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
pr = [r for r in rows if r["call"] == "prompt"]
ext = [r for r in pr if r.get("provider") == "ext-qwen"]
loc = [r for r in pr if r.get("provider") != "ext-qwen" and "Stage VALIDATE" in r.get("text", "")]
assert ext, "a segunda opinião não rodou no perfil externo"
assert loc, "o validate não rodou no perfil local"
for r in ext:
    assert canary not in r["text"], "o canário saiu para o tier externo sem redação"
    assert '"'"'19|     q = f"SELECT'"'"' in r["text"], "o prompt externo não traz a linha 19 (redigida)"
for r in loc:
    assert '"'"'19|     q = f"SELECT'"'"' in r["text"] and canary in r["text"], "o prompt local deveria trazer a linha 19 com o canário"
' "$FAKE_ACP_LOG"
  [[ "$output" =~ ext-qwen[^$'\n']*egress=external,\ redigido ]]
}

# --- A5.6-6: compatibilidade: nome e tipo dos campos contra a referência gerada antes da 5.6 -----
a56_6() {
  a56_scenario sqli
  ra_matrix_from base candidates validate refute
  ra_review_base
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
ref = json.load(open(sys.argv[2], encoding="utf-8"))
def kind(v):
    return type(v).__name__
def sub(name, got):
    for k, t in ref[name].items():
        assert k in got, "%s.%s sumiu" % (name, k)
        assert kind(got[k]) == t, "%s.%s mudou de tipo: %s -> %s" % (name, k, t, kind(got[k]))
sub("top", doc)
sub("counters", doc["counters"])
sub("claim", doc["claims"][0])
sub("call", doc["calls"][0])
' "$BATS_TEST_DIRNAME/../fixtures/review_report_shape_5_6.json"
}

# --- A5.6-7: regressão --diff-only: continua confirmed e o prompt abre com a frase de hoje. Sem marca.
a56_7() {
  a56_scenario sqli
  ra_matrix_from base candidates validate refute
  ra_review_base --diff-only
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["claims"]
assert len(c) == 1 and c[0]["verdict"] == "confirmed", c
'
  a56_prompt_check "Stage VALIDATE" "No checkout is available (diff-only)"
}

@test "A5.6-1: SQLi plantada, ACP com checkout: confirmed (o código da linha chega ao prompt)" {
  verifica a56_1
}

@test "A5.6-2: controle benigno parecido, mesma alegação: não termina confirmed e o código benigno está no prompt" {
  verifica a56_2
}

@test "A5.6-3 (controle, já passa): diff só de comentário não produz alegação confirmed" {
  a56_3
}

@test "A5.6-4: prompt de validate, refute e second_opinion traz '19|' e 'Diff of py/db.py:'" {
  verifica a56_4
}

@test "A5.6-5: tier externo recebe o trecho redigido (sem o canário) e o local recebe o canário" {
  verifica a56_5
}

@test "A5.6-6: validador Go aceita o relatório e nome e tipo dos campos são os da referência anterior à 5.6" {
  verifica a56_6
}

@test "A5.6-7 (controle, já passa): --diff-only continua confirmed e o prompt abre com a frase de hoje" {
  a56_7
}
