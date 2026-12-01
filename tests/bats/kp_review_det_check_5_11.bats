#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.11 (#473): a checagem determinística (`CONFIRMED` contradito pela
# evidência vira `REFUTED`) só acusa com duração de verdade, lê a linha alegada no trecho numerado da 5.6 e
# grava a resposta do modelo como ele a deu. Especificação: docs/desenho/5.11.md, seção "Especificação para a
# aceitação do QA" (A5.11-n). Épico kp-review-hardening (uma PR só, com a 5.12 e a 5.13).
#
# Pendente = `pendente 5.11 "#473" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
# Controles que já passam hoje e entram como `verifica`, nunca pendentes: A5.11-1, A5.11-3, A5.11-5 e A5.11-6.
# Vermelhos hoje (pendentes): A5.11-2 e A5.11-4.
#
# Cenário (o da 5.6): modo --base com checkout, transporte ACP, o fake, CLAIM em py/db.py:19, matriz derivada
# da versionada só com candidates, validate e refute. Muda só a linha 19 do commit e o FAKE_ACP_VERDICT.
# py/db.py tem 23 linhas: 19 = alvo (muda), 20 = `rows = {`, 21 = vazia, 22 = `}`, as três últimas como
# contexto do hunk (a 22 fica fora do intervalo da alegação na linha 19, e a 21 é a linha vazia do caso do
# Loc errado por um). O `}` fecha o dict da 20: o arquivo é Python válido, sem aviso do ruff (o `locals()` da 23 usa o alvo). Com um `}` solto o scanner
# (ruff) imprime o trecho `21 |` do erro de sintaxe, e a checagem de hoje o lê na evidência e refuta o
# caso da linha vazia; isso é um achado do cenário (a saída do scanner não entra na checagem pelo contrato 5
# da 5.11), mas depende do scanner do host e do CI, por isso não vira teste.
#
# Hermético: o estágio 1 roda ruff e bandit no arquivo alterado, e a checagem de hoje lê a saída do scanner
# como evidência (`DetEvidence`). Com o bandit real, o B608 imprime `19<TAB>    q = f"..."`, a checagem acha a
# linha e a nota "k8s"/"md5sum" vira REFUTED: A5.11-1 e A5.11-5 ficam vermelhos hoje no host que tem bandit
# (e verdes no CI, onde ele não existe). Para o resultado não depender do host, os testes põem os stubs mudos
# de ruff/bandit na frente do PATH (a511_mute_scanners). Depois da 5.11 a checagem só lê o trecho, e o
# resultado é o mesmo com ou sem scanner.
#
# Fora do que dá para testar de fora: as tabelas de durações e de literais (contratos 1 a 3) e cada ramo de
# `ConfirmedContradictsExcerpt` são das funções puras, no teste de unidade FPC (D5.11-1..4); aqui só o
# efeito no relatório e no stdout.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

LINE_BASE='    cur.execute("SELECT * FROM users WHERE name = ?", (name,))'
LINE_SQLI='    q = f"SELECT * FROM users WHERE name LIKE '"'%{name}%'"'"'
LINE_TIMEOUT='    timeout = 10'
LINE_500='    return Response(status=500)'

# py/db.py com 22 linhas; $1 = o conteúdo da linha 19.
a511_db_py() {
  mkdir -p "$RA_REPO/py"
  {
    printf '%s\n' '"""Consultas de usuarios."""' 'import sqlite3' '' '' 'def connect(path):' \
      '    conn = sqlite3.connect(path)' '    conn.row_factory = sqlite3.Row' '    return conn' '' '' \
      'def find_users_by_name(conn, name):' '    """Usuarios cujo nome contem o texto."""' \
      '    cur = conn.cursor()' '    # o nome vem da requisicao' '    if not name.strip():' \
      '        return []' '    # monta a consulta' '    name = name.strip()'
    printf '%s\n' "$1" '    rows = {' '' '}' '    return locals(), rows, cur'
  } >"$RA_REPO/py/db.py"
  [ "$(sed -n 19p "$RA_REPO/py/db.py")" = "$1" ]
  [ "$(sed -n 22p "$RA_REPO/py/db.py")" = "}" ]
}

# ruff/bandit mudos (os stubs da fixture) na frente do PATH, numa pasta própria: o ra_review_base filtra do PATH
# tudo o que contém o caminho de bin-stubs, e `bin-stubs-lint` contém (kp_lint_gate_path seria descartado).
a511_mute_scanners() {
  local d="${BATS_TEST_TMPDIR}/mute-scanners" t
  mkdir -p "$d"
  for t in ruff bandit; do ln -sf "$KP_LINT_STUB_PATH/$t" "$d/$t"; done
  export PATH="$d:$PATH"
}

# Cenário: $1 = conteúdo da linha 19 do commit; $2 = linha do CLAIM (padrão 19); $3 = o veredito do modelo (nota).
# Gera o repositório (base parametrizada + commit) e o ambiente; quem chama roda ra_review_base.
a511_scenario() {
  ra_env_base acp
  a511_mute_scanners
  a511_db_py "$LINE_BASE"
  ra_commit "base com a busca parametrizada"
  a511_db_py "$1"
  ra_commit "head"
  ra_matrix_from base candidates validate refute
  export FAKE_ACP_CLAIMS="CLAIM|py/db.py:${2:-19}|HIGH|${4:-SQL injection via f-string}"
  export FAKE_ACP_VERDICT="VERDICT|CONFIRMED|py/db.py:${2:-19}|$3"
}

# O relatório tem uma alegação e ela termina com este veredito; valida pelo validador Go.
a511_verdict_is() { # a511_verdict_is <confirmed|refuted>
  ra_json "$RA_REPORT" '
c = doc["claims"]
assert len(c) == 1 and c[0]["verdict"] == sys.argv[2], c
' "$1"
  ra_validate "$RA_REPORT"
}

# --- A5.11-1 (controle): nota sem duração de verdade ("k8s", "md5sum") não derruba o confirmed ----
a511_1() {
  a511_scenario "$LINE_SQLI" 19 'line 19 interpolates name; the same pattern runs on k8s and pipes md5sum'
  ra_review_base
  [ "$status" -eq 0 ]
  a511_verdict_is confirmed
}

# --- A5.11-2: contradição real (nota 5s, código timeout = 10): confirmed vira refuted ---------------
# A opinião gravada é a do modelo (kind confirmed, a nota dele); o motivo da troca fica no veredito.
a511_2_check() {
  [ "$status" -eq 0 ]
  a511_verdict_is refuted
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["refutation"] == "evidência determinística contradiz o veredito", c["refutation"]
ops = c["opinions"]
assert len(ops) == 1, ops
assert ops[0]["kind"] == "confirmed" and ops[0]["note"] == "line 19 sets a 5s timeout", ops
'
  local refuted
  refuted="$(printf '%s\n' "$output" | sed -n '/^### Refuted/,/^### /p')"
  [[ "$refuted" == *"confirmou: line 19 sets a 5s timeout"* ]] || { echo "sem 'confirmou: ...' em ### Refuted" >&2; return 1; }
}

a511_2() {
  a511_scenario "$LINE_TIMEOUT" 19 'line 19 sets a 5s timeout' 'request without a sane timeout'
  ra_review_base
  a511_2_check
}

# --- A5.11-3 (controle): outra linha citada, e Loc errado por um, não derrubam o confirmed ------------
a511_3() {
  # (a) a nota cita também a 22 (um `}`, fora do intervalo da alegação na 19)
  a511_scenario "$LINE_SQLI" 19 'line 19 builds the query; line 22 closes the function'
  ra_review_base
  [ "$status" -eq 0 ]
  a511_verdict_is confirmed
  # (b) a alegação veio na linha 21 (vazia): o decisor diz onde está o defeito
  a511_scenario "$LINE_SQLI" 21 'line 21 is blank; the SQLi is at line 19'
  ra_review_base
  [ "$status" -eq 0 ]
  a511_verdict_is confirmed
}

# --- A5.11-4: o A5.11-2 com --diff-only também sai refuted ----------------------------------------
a511_4() {
  a511_scenario "$LINE_TIMEOUT" 19 'line 19 sets a 5s timeout' 'request without a sane timeout'
  ra_review_base --diff-only
  a511_2_check
}

# --- A5.11-5 (controle): "500s" não é duração (o 500 do status é o valor) ------------------------------
a511_5() {
  a511_scenario "$LINE_500" 19 'line 19 returns 500s to the client' 'returns a server error'
  ra_review_base
  [ "$status" -eq 0 ]
  a511_verdict_is confirmed
}

# --- A5.11-6 (controle): o relatório de cada cenário confirmed passa no validador (saída 0) ---------
a511_6() {
  a511_scenario "$LINE_SQLI" 19 'line 19 interpolates name; the same pattern runs on k8s and pipes md5sum'
  ra_review_base
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  [ "$("${BATS_FILE_TMPDIR}/kp-phased-report-validate" "$RA_REPORT")" = "ok" ]
}

@test "A5.11-1 (controle): nota com k8s e md5sum não derruba o confirmed" {
  verifica a511_1
}

@test "A5.11-2: nota '5s' contra 'timeout = 10': refuted pela checagem, opinião do modelo gravada como confirmed" {
  verifica a511_2
}

@test "A5.11-3 (controle): outra linha citada (fora do intervalo) e Loc na linha vazia não derrubam o confirmed" {
  verifica a511_3
}

@test "A5.11-4: o A5.11-2 com --diff-only também sai refuted" {
  verifica a511_4
}

@test "A5.11-5 (controle): '500s' contra 'status=500' não é duração e não derruba o confirmed" {
  verifica a511_5
}

@test "A5.11-6 (controle): o relatório confirmed passa no kp-phased-report-validate (saída 0)" {
  verifica a511_6
}
