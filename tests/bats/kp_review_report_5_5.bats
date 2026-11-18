#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.5 (#465): modelo e tokens de cada chamada no relatório (fonte
# sessão > proxy > alias) e o `auto` como família própria na segunda opinião, com as duas respostas
# visíveis. Especificação: docs/desenho/5.5.md (revisto em 2026-11-17), seção "Especificação para a
# aceitação do QA" (A5.5-n). Épica kp-review-report (PR A, com a 5.4 e a 5.6).
#
# Pendente = `pendente 5.5 "#465" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
#
# Dependências de dublê (itens D do dev, no fakeagent: FAKE_ACP_RESOLVED_MODELS e
# FAKE_ACP_SESSION_EVENTS_DIR = D5.5-13; FAKE_ACP_ON_PROMPT_CMD = D5.5-21): enquanto o fake não as
# tiver, os testes que as usam falham (falha esperada, e continuam pendentes depois do fake até a feature).
# Não implemento o fake aqui: ele é código de teste do dev, com teste próprio.
#
# Fora do que dá para testar de fora: o join do proxy em segundos fracionários, o teto de 4 MiB, o link
# simbólico no events.jsonl, o `immutable=1` e "a conexão do proxy é só leitura" (D5.5-8, D5.5-16..19).
# Aqui só a fonte observada no relatório (A5.5-8..11).

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

# Perfis do `providers list` do stub. gpt-dec decide; auto-2nd é a segunda opinião apontada pela matriz.
PROV_AUTO='{"providers":[{"name":"gpt-dec","baseUrl":"http://127.0.0.1:8091/v1","model":"gpt-5","active":true},{"name":"auto-2nd","baseUrl":"http://127.0.0.1:8092/v1","model":"auto","active":false}]}'
PROV_UNKNOWN='{"providers":[{"name":"gpt-dec","baseUrl":"http://127.0.0.1:8091/v1","model":"gpt-5","active":true},{"name":"auto-2nd","baseUrl":"http://127.0.0.1:8092/v1","model":"not-a-model","active":false}]}'

# Fake grava os events.jsonl do "zero" e o KP os lê pelo ponto configurável.
ra_session_events() { # ra_session_events <modelos separados por vírgula>
  export RA_EVENTS="${BATS_TEST_TMPDIR}/zero-sessions"
  mkdir -p "$RA_EVENTS"
  export FAKE_ACP_SESSION_EVENTS_DIR="$RA_EVENTS"
  export FAKE_ACP_RESOLVED_MODELS="$1"
  export KP_HARNESS_SESSION_EVENTS="${RA_EVENTS}/{session}/events.jsonl"
}

# Matriz de 2 chamadas por arquivo: candidatos + validate (alegação MEDIUM, sem refute nem segunda opinião).
ra_two_calls_matrix() { # $1 = new|continue (sessão do validate); $2 = texto extra no prompt (opcional)
  ra_matrix '{"stages":[
    {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file} '"${2:-}"'"},
    {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"'"$1"'","prompt":"Stage VALIDATE {claim_loc} '"${2:-}"'"}]}'
}

# --- A5.5-1: modelo e tokens da sessão -----------------------------------------------------------
a55_1() {
  ra_env_pr acp
  ra_session_events "vendor-a/m1,vendor-b/m2"
  ra_two_calls_matrix new
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
calls = doc["calls"]
assert len(calls) == 2, calls
assert [c["models_responded"] for c in calls] == [["vendor-a/m1"], ["vendor-b/m2"]], [c.get("models_responded") for c in calls]
for c in calls:
    assert c["usage_source"] == "session_events", c
    assert c["prompt_tokens"] > 0 and c["completion_tokens"] > 0, c
    assert c["model_source"] == "session", c
    assert c["proxy_join"] == "off", c
    assert c["profile"], c
'
  [[ "$output" == *"modelo: vendor-a/m1 (fonte: sessão)"* ]]
  [[ "$output" != *"tokens=n/d"* ]]
}

# --- A5.5-2: session: continue não herda o modelo nem os tokens da chamada anterior --------------
a55_2() {
  ra_env_pr acp
  ra_session_events "vendor-a/m1,vendor-b/m2"
  ra_two_calls_matrix continue
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["calls"]
assert len(c) == 2, c
# a leitura da sessão foi usada nas duas (guarda: sem isso o "não herda" passaria no vazio)
assert all(x["model_source"] == "session" and x["usage_source"] == "session_events" for x in c), c
assert c[0]["models_responded"] == ["vendor-a/m1"], c[0]["models_responded"]
assert c[1]["models_responded"] == ["vendor-b/m2"], "a 2ª chamada herdou a 1ª: %r" % c[1]["models_responded"]
assert c[1]["prompt_tokens"] == c[0]["prompt_tokens"], "tokens acumulados da sessão (a 2ª chamada deveria ter só os seus): %r" % [x["prompt_tokens"] for x in c]
'
}

# --- A5.5-3: o prompt, que está no events.jsonl, nunca sai ---------------------------------------
a55_3() {
  ra_env_pr acp
  ra_session_events "vendor-a/m1,vendor-b/m2"
  ra_two_calls_matrix new "PROMPT-MARKER"
  ra_review_pr
  [ "$status" -eq 0 ]
  # premissa: o marcador está mesmo nos eventos da sessão (senão a ausência abaixo não prova nada)
  grep -rq "PROMPT-MARKER" "$RA_EVENTS"
  # a leitura aconteceu (a fonte é a sessão) e o marcador não vazou
  ra_json "$RA_REPORT" 'assert all(c["model_source"] == "session" for c in doc["calls"]), doc["calls"]'
  [[ "$output" != *"PROMPT-MARKER"* ]]
  ! grep -q "PROMPT-MARKER" "$RA_REPORT"
}

# --- A5.5-4..7: GPT decide, o auto discorda; o KP mantém refuted e mostra as duas respostas ------
SECOND_MATRIX='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"},
  {"id":"validate","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc} {claim_text}"},
  {"id":"second_opinion","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","require_different_family":true,"profile":"auto-2nd","when":{"min_severity":"HIGH"},"prompt":"Stage SECOND {claim_loc} {claim_text}"}]}'

# Cenário comum. $1 = providers; $2 = "consent" para passar --allow-external-tier. Gera $RA_REPORT e $output.
a55_second_scenario() {
  ra_env_pr acp
  ra_providers "$1"
  ra_matrix "$SECOND_MATRIX"
  ra_session_events "vendor-a/m1,vendor-b/m2"
  export FAKE_ACP_CLAIMS='CLAIM|README.md:1|HIGH|claim-alta'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|README.md:1|o validate confirmou'
  export FAKE_ACP_ANSWER='VERDICT|REFUTED|README.md:1|o auto discorda'
  if [ "${2:-}" = consent ]; then
    ra_review_pr --allow-external-tier
  else
    ra_review_pr
  fi
}

a55_4() {
  a55_second_scenario "$PROV_AUTO" consent
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["claims"]
assert len(c) == 1, c
assert c[0]["verdict"] == "refuted" and c[0]["tier"] == "second_opinion", c[0]
ops = c[0]["opinions"]
assert [o["kind"] for o in ops] == ["confirmed", "refuted"], ops
assert [o["stage"] for o in ops] == ["validate", "second_opinion"], ops
assert ops[0]["profile"] == "gpt-dec" and ops[1]["profile"] == "auto-2nd", ops
for o in ops:
    assert o["models_responded"] and o["model_source"] == "session", o
    assert o["note"], o
'
  # a segunda opinião foi chamada (no log do fake) e saiu redigida
  [[ "$output" =~ auto-2nd[^$'\n']*egress=external,\ redigido ]] || { echo "sem 'egress=external, redigido' na linha do auto-2nd" >&2; return 1; }
  # o comentário mostra a divergência, com as duas respostas, o modelo e a fonte de cada uma
  "$KP_BIN/kp-code-review-pr-comment" --from-report "$RA_REPORT" --summary --dry-run >"${BATS_TEST_TMPDIR}/summary.txt" 2>&1
  python3 -I -c '
import sys
t = open(sys.argv[1], "rb").read().decode("utf-8")
assert "Divergências (1)" in t, "sem a seção Divergências (1)"
i = t.index("Divergências (1)")
sec = t[i:]
assert "o validate confirmou" in sec and "o auto discorda" in sec, "faltou uma das duas respostas na seção"
assert sec.count("(fonte: sessão)") >= 2, "cada resposta deve trazer o modelo e a fonte"
' "${BATS_TEST_TMPDIR}/summary.txt"
}

a55_5() {
  a55_second_scenario "$PROV_AUTO" noconsent
  [ "$status" -eq 0 ]
  # o auto-2nd nunca foi chamado
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
bad = [r for r in rows if r["call"] == "prompt" and r.get("provider") == "auto-2nd"]
assert not bad, "o auto-2nd foi chamado sem consentimento: %r" % bad
assert any(r["call"] == "prompt" and "Stage VALIDATE" in r.get("text", "") for r in rows), "o validate nem rodou"
' "$FAKE_ACP_LOG"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "unverified", c
assert "egress externo não autorizado" in json.dumps(c, ensure_ascii=False), c
ops = c["opinions"]
assert [(o["stage"], o["kind"]) for o in ops] == [("validate", "confirmed"), ("second_opinion", "unverifiable")], ops
assert ops[1]["profile"] == "" and ops[1]["models_responded"] == [] and ops[1]["model_source"] == "alias", ops[1]
assert doc["status"] == "partial" or doc["counters"]["unverified"] == 1, doc["status"]
'
}

a55_6() {
  a55_second_scenario "$PROV_UNKNOWN" consent
  [ "$status" -eq 0 ]
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
bad = [r for r in rows if r["call"] == "prompt" and r.get("provider") == "auto-2nd"]
assert not bad, "o fake recebeu a chamada do perfil de família desconhecida: %r" % bad
' "$FAKE_ACP_LOG"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "unverified", c
assert "família da segunda opinião desconhecida" in json.dumps(c, ensure_ascii=False), c
ops = c["opinions"]
assert [(o["stage"], o["kind"]) for o in ops] == [("validate", "confirmed"), ("second_opinion", "unverifiable")], ops
assert ops[1]["profile"] == "" and ops[1]["models_responded"] == [], ops[1]
'
}

# O cano lê `[.claims[] | select(.verdict == "refuted" and .tier == "second_opinion")] | length`.
a55_7() {
  a55_second_scenario "$PROV_AUTO" consent
  [ "$status" -eq 0 ]
  ra_shape_check "$RA_REPORT"
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
n = len([c for c in doc["claims"] if c["verdict"] == "refuted" and c["tier"] == "second_opinion"])
assert n == 1, "a consulta do cano deveria dar 1, deu %d" % n
assert doc["claims"][0]["opinions"], "as duas respostas deveriam estar gravadas"
'
}

# --- A5.5-8..11: fonte proxy, ambíguo, alias, perfil fora do proxy -------------------------------
# O "proxy" é um SQLite criado aqui; o fake roda FAKE_ACP_ON_PROMPT_CMD a cada prompt, e o executável
# insere as linhas que o proxy teria gravado. A sessão fica desligada.
ra_proxy_db() {
  export RA_DB="${BATS_TEST_TMPDIR}/freeapi.db"
  rm -f "$RA_DB"
  python3 -I -c '
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.execute("""CREATE TABLE requests (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT, latency_ms INTEGER,
  status TEXT, platform TEXT, model_id TEXT, served_model TEXT, input_tokens INTEGER, output_tokens INTEGER,
  client_user_agent TEXT, client_ip TEXT, error TEXT)""")
c.commit()
' "$RA_DB"
  export RA_ON_PROMPT="${BATS_TEST_TMPDIR}/on-prompt.sh"
  cat >"$RA_ON_PROMPT" <<'SH'
#!/usr/bin/env bash
# Faz o papel do proxy: uma linha success por prompt (e, em RA_EXTRA_LATENCY, uma segunda, de outra chamada).
exec python3 -I -c '
import os, sqlite3, sys
c = sqlite3.connect(sys.argv[1])
rows = [(1000, "vendor-p/m9", "prov-z")]
if os.environ.get("RA_EXTRA_LATENCY"):
    rows.append((int(os.environ["RA_EXTRA_LATENCY"]), "vendor-alheio/x1", "prov-outro"))
for lat, model, plat in rows:
    c.execute("INSERT INTO requests (created_at, latency_ms, status, platform, model_id, served_model, input_tokens,"
              " output_tokens, client_user_agent, client_ip, error) VALUES (datetime(\"now\"), ?, \"success\", ?, ?, \"\","
              " 100, 7, \"kp-test/1\", \"198.51.100.7\", \"\")", (lat, plat, model))
c.commit()
' "$RA_DB"
SH
  chmod +x "$RA_ON_PROMPT"
  export FAKE_ACP_ON_PROMPT_CMD="$RA_ON_PROMPT"
}

ra_proxy_env() { # $1 = baseUrl do perfil
  ra_env_pr acp
  ra_proxy_db
  export KP_HARNESS_SESSION_EVENTS=off
  export KP_PROXY_REQUESTS_DB="$RA_DB" KP_PROXY_BASE_URL="http://localhost:3001/v1" KP_PROXY_CLIENT_UA="kp-test/"
  ra_providers '{"providers":[{"name":"proxied","baseUrl":"'"$1"'","model":"gpt-5","active":true}]}'
  ra_two_calls_matrix new
}

a55_8() {
  ra_proxy_env "http://localhost:3001/v1"
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["calls"]
assert len(c) == 2, c
for x in c:
    assert x["models_responded"] == ["vendor-p/m9"], x
    assert x["providers_responded"] == ["prov-z"], x
    assert x["model_source"] == "proxy" and x["proxy_join"] == "matched", x
    # os tokens são os do transporte (o proxy só desempata): 100 de entrada, sem descontar o cache
    assert x["usage_source"] == "transport" and x["prompt_tokens"] == 100, x
'
  [[ "$output" == *"modelo: vendor-p/m9 (fonte: proxy)"* ]]
}

a55_9() {
  ra_proxy_env "http://localhost:3001/v1"
  export RA_EXTRA_LATENCY=600000
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
for x in doc["calls"]:
    assert x["models_responded"] == [] and x["model_source"] == "alias" and x["proxy_join"] == "ambiguous", x
    assert "vendor-p/m9" not in json.dumps(x) and "vendor-alheio/x1" not in json.dumps(x), x
'
  [[ "$output" == *"(fonte: alias, não resolvido; proxy ambíguo)"* ]]
  [[ "$output" != *"modelo: vendor-p/m9"* && "$output" != *"modelo: vendor-alheio/x1"* ]]
}

# Pede o modelo `auto`: o fakeagent passa a oferecê-lo no D5.5-23 (item do dev); até lá a chamada falha.
a55_10() {
  ra_env_pr acp
  export KP_HARNESS_SESSION_EVENTS=off
  ra_matrix '{"stages":[
    {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","model":"auto","prompt":"Stage CANDIDATES for {file}"},
    {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","model":"auto","prompt":"Stage VALIDATE {claim_loc}"}]}'
  ra_review_pr
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
c = doc["calls"]
assert len(c) == 2, c
for x in c:
    assert x["models_responded"] == [] and x["model_source"] == "alias", x
    assert x["model_alias"] == "auto" and x["proxy_join"] == "off", x
'
  [[ "$output" == *"modelo: auto (fonte: alias, não resolvido)"* ]]
}

a55_11() {
  ra_proxy_env "http://localhost:3002/v1"
  ra_review_pr
  [ "$status" -eq 0 ]
  # a linha do banco existe (guarda: o fake rodou o executável), mas o perfil não é o do proxy
  python3 -I -c '
import sqlite3, sys
n = sqlite3.connect(sys.argv[1]).execute("select count(*) from requests").fetchone()[0]
assert n >= 1, "o executável por prompt não rodou: a premissa do teste (linha no banco) não existe"
' "$RA_DB"
  ra_json "$RA_REPORT" '
for x in doc["calls"]:
    assert x["proxy_join"] == "off" and x["model_source"] == "alias" and x["models_responded"] == [], x
'
}

@test "A5.5-1: modelo e tokens por chamada vêm da sessão (calls[], markdown, sem tokens=n/d)" {
  verifica a55_1
}

@test "A5.5-2: session continue não herda o modelo nem os tokens da chamada anterior" {
  verifica a55_2
}

@test "A5.5-3: o prompt gravado em events.jsonl não vaza para relatório, stdout nem stderr" {
  verifica a55_3
}

@test "A5.5-4: GPT confirma, auto refuta: refuted/second_opinion, as duas opinions, comentário e egress redigido" {
  verifica a55_4
}

@test "A5.5-5: sem --allow-external-tier o auto não é chamado: unverified, opinions com unverifiable e profile vazio" {
  verifica a55_5
}

@test "A5.5-6: perfil de família desconhecida falha fechado, sem chamada ao fake, com a opinião registrada" {
  verifica a55_6
}

@test "A5.5-7: compatibilidade: campos existentes mantêm nome e tipo e a consulta do cano dá 1" {
  verifica a55_7
}

@test "A5.5-8: fonte proxy quando a sessão não resolve e o join casa (modelo, provedor, tokens do transporte)" {
  verifica a55_8
}

@test "A5.5-9: linha alheia na janela deixa o proxy ambíguo: nenhum modelo gravado, fonte alias" {
  verifica a55_9
}

@test "A5.5-10: só o alias: models_responded vazio, model_alias gravado, proxy_join off" {
  verifica a55_10
}

# --- A5.5-12: a tabela de famílias é a do KP instalado, nunca a do checkout revisado --------------
# O commit revisado traz um model-families.json que põe gpt-5 na família `auto`. Se o KP o usasse, decisor
# e segunda opinião seriam da mesma família ("mesma família"); com a tabela do KP eles diferem e a segunda
# opinião roda. (Sem a tabela instalada a segunda opinião falharia fechada: coberto no D5.5-22, o teste de
# caixa-preta não tem como tirar a tabela do KP instalado sem alterar a instalação.)
a55_12() {
  ra_env_base acp
  ra_providers "$PROV_AUTO"
  ra_matrix "$SECOND_MATRIX"
  printf 'b\n' >"$RA_REPO/a.txt"
  python3 -I -c '
import json, sys
t = json.load(open(sys.argv[1], encoding="utf-8"))
for f in t["families"]:
    if f["id"] == "gpt":
        f["match"] = [m for m in f["match"] if m != "gpt"]
    if f["id"] == "auto":
        f["match"] = f.get("match", []) + ["gpt"]
t["families"].append({"id": "auto", "match": ["gpt"]}) if not any(f["id"] == "auto" for f in t["families"]) else None
json.dump(t, open(sys.argv[1], "w", encoding="utf-8"))
' "$RA_REPO/templates/kp-review-phased/model-families.json"
  ra_commit "head com tabela de familias propria"
  export FAKE_ACP_CLAIMS='CLAIM|a.txt:1|HIGH|claim-alta'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|a.txt:1|o validate confirmou'
  export FAKE_ACP_ANSWER='VERDICT|REFUTED|a.txt:1|o auto discorda'
  ra_review_base --allow-external-tier
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
assert "mesma família" not in json.dumps(doc["claims"], ensure_ascii=False), "a tabela do checkout foi usada"
assert [c for c in doc["claims"] if c["tier"] == "second_opinion" and c["verdict"] == "refuted"], doc["claims"]
'
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
assert any(r["call"] == "prompt" and r.get("provider") == "auto-2nd" for r in rows), "a segunda opinião não rodou no auto-2nd"
' "$FAKE_ACP_LOG"
}

@test "A5.5-11: perfil com outro baseUrl não consulta o proxy, mesmo havendo linha no banco" {
  verifica a55_11
}

@test "A5.5-12: a tabela de famílias do checkout revisado é ignorada; vale a do KP instalado" {
  verifica a55_12
}
