#!/usr/bin/env bats
# keen-platypus#533 (caso de campo: data-boar#2436, um CRITICAL falso de "unterminated string" em
# tests/test_postgres_posture_integration.py:143, que dois modelos confirmaram lendo o prompt redigido, quebrado
# pelo kp-redact antigo, enquanto o arquivo real parseia). De ponta a ponta, com o fakeagent (ACP):
#   1. a redação troca só o valor do segredo: a linha que chega ao modelo externo mantém aspas e vírgula;
#   2. uma alegação de sintaxe CONFIRMADA sobre um .py cujo arquivo real compila vira `refuted`
#      (`falso_positivo_sintaxe`, counters.syntax_false_positives), com o redator antigo (fixture do caso) e num
#      tier local, sem redação; o comentário do PR a lista à parte ("Descartadas pelo KP"), nunca escondida;
#   3. sem parser (YAML), a alegação sobre a linha que chegou redigida vira `refuted` (`redaction_artifact`);
#   4. um erro de sintaxe real continua confirmado; uma alegação de segredo no código também, mesmo com a
#      nota do modelo usando palavra de sintaxe e a linha redigida (revisão do 43019ebb, B1);
#   5. a marca do KP fica em claims[].kp_check {kind, reason}; a nota do modelo fica como ele escreveu (S2).

load test_helper
load review_accept_helper

setup_file() {
  ra_setup_file
  (cd "${BATS_TEST_DIRNAME}/../../go/kp-redact" && go build -o "${BATS_FILE_TMPDIR}/kp-redact" .)
  # o kp-redact de antes do #533, só a regra que quebrou a linha: `"password": "x",` -> `"password: [REDACTED:secret]`
  cat >"${BATS_FILE_TMPDIR}/kp-redact-old" <<'EOF'
#!/usr/bin/env bash
exec sed -E 's/(password)"?([[:space:]]*[:=][[:space:]]*)"?[^[:space:]]+/\1\2[REDACTED:secret]/'
EOF
  chmod +x "${BATS_FILE_TMPDIR}/kp-redact-old"
}

PROV_EXT_ONLY='{"providers":[{"name":"ext-qwen","baseUrl":"https://openrouter.ai/api/v1","model":"qwen3","active":true}]}'
PROV_LOCAL_ONLY='{"providers":[{"name":"gpt-dec","baseUrl":"http://127.0.0.1:8091/v1","model":"gpt-5","active":true}]}'

# rr_scenario <ext|local> <arquivo> <linha> <alegação> <nota do veredito>; o arquivo vem em $RR_BODY.
# A linha do segredo é a 4, como o :143 da data-boar#2436 (o resto da linha é o mesmo dicionário).
rr_scenario() {
  ra_env_base acp
  export KP_REDACT_BIN="${KP_REDACT_BIN_OVERRIDE:-${BATS_FILE_TMPDIR}/kp-redact}"
  mkdir -p "$RA_REPO/$(dirname "$2")"
  printf '%s' "$RR_BODY" >"$RA_REPO/$2"
  ra_commit "head com a configuracao"
  if [ "$1" = ext ]; then ra_providers "$PROV_EXT_ONLY"; else ra_providers "$PROV_LOCAL_ONLY"; fi
  ra_matrix_from base candidates validate
  export FAKE_ACP_CLAIMS="CLAIM|$2:$3|CRITICAL|$4"
  export FAKE_ACP_VERDICT="VERDICT|CONFIRMED|$2:$3|$5"
  if [ "$1" = ext ]; then ra_review_base --allow-external-tier; else ra_review_base; fi
}

PY_OK=$'"""cfg"""\nCONF = {\n    "user": "reader",\n    "password": "secret",\n}\n'
PY_BROKEN=$'"""cfg"""\nCONF = {\n    "user": "reader",\n    "password": "secret,\n}\n'
YAML_CFG=$'db:\n  user: reader\n  host: db\n  password: secret\n'

rr_counters() { # rr_counters <false_pos> <artifacts> <unchecked>
  ra_json "$RA_REPORT" '
c = doc["counters"]
want = [int(x) for x in sys.argv[2:5]]
got = [c["syntax_false_positives"], c["redaction_artifacts"], c["syntax_unchecked"]]
assert got == want, (got, want)
' "$1" "$2" "$3"
}

@test "redação: a linha do segredo chega ao modelo externo com a sintaxe intacta" {
  RR_BODY="$PY_OK" rr_scenario ext py/cfg.py 4 "Hardcoded password in the config" "the literal is in the source"
  [ "$status" -eq 0 ]
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
val = [r for r in rows if r["call"] == "prompt" and "Stage VALIDATE" in r.get("text", "")]
assert val, "o validate não rodou"
for r in val:
    t = r["text"]
    assert "\"secret\"" not in t, "o segredo saiu sem redação"
    assert "4|     \"password\": \"[REDACTED:secret]\"," in t, "a linha 4 não chegou com aspas e vírgula"
' "$FAKE_ACP_LOG"
}

@test "sintaxe: caso data-boar#2436 (prompt redigido quebrado, arquivo real válido) vira falso_positivo_sintaxe e o comentário a lista à parte" {
  KP_REDACT_BIN_OVERRIDE="${BATS_FILE_TMPDIR}/kp-redact-old" RR_BODY="$PY_OK" \
    rr_scenario ext py/cfg.py 4 "Unterminated string literal: the password value is never closed" \
    "line 4 has an unterminated string"
  [ "$status" -eq 0 ]
  grep -Fq '"password: [REDACTED:secret]' "$FAKE_ACP_LOG" # o fixture reproduz o prompt quebrado
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "refuted", c
assert c["kp_check"]["kind"] == "falso_positivo_sintaxe", c
assert c["kp_check"]["reason"] == c["refutation"] and "python3 3." in c["refutation"], c
assert c["evidence"] == "line 4 has an unterminated string", c
assert doc["counters"]["confirmed"] == 0, doc["counters"]
'
  rr_counters 1 0 0
  grep -Fq '"kind": "falso_positivo_sintaxe"' "$RA_REPORT"
  # o cenário roda em --base (sem PR); o comentário exige repo/pr: uma cópia do relatório recebe os dois
  local pr_report="${BATS_TEST_TMPDIR}/report-pr.json"
  python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); d["repo"]="DataBoar/data-boar"; d["pr"]="2436"; json.dump(d,open(sys.argv[2],"w"))' \
    "$RA_REPORT" "$pr_report"
  run "$KP_BIN/kp-code-review-pr-comment" --from-report "$pr_report" --summary --dry-run
  printf '%s\n' "$output" >"${BATS_TEST_TMPDIR}/summary.txt"
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -Fq "<details><summary>Descartadas pelo KP (1)" "${BATS_TEST_TMPDIR}/summary.txt"
  grep -Fq "Unterminated string literal: the password value is never closed" "${BATS_TEST_TMPDIR}/summary.txt"
  ! grep -Fq "<summary>Refutadas" "${BATS_TEST_TMPDIR}/summary.txt"
}

@test "sintaxe: num tier local, sem redação, o arquivo real que compila também refuta" {
  RR_BODY="$PY_OK" rr_scenario local py/cfg.py 4 "SyntaxError: unterminated string literal" "never closed"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["claims"][0]["verdict"] == "refuted", doc["claims"][0]'
  rr_counters 1 0 0
}

@test "sintaxe: um erro de sintaxe real continua confirmado, mesmo com a linha redigida" {
  RR_BODY="$PY_BROKEN" rr_scenario ext py/cfg.py 4 "Unterminated string literal" "line 4 is never closed"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["claims"][0]["verdict"] == "confirmed", doc["claims"][0]'
  rr_counters 0 0 0
}

@test "redação: sem parser (YAML), a alegação sobre a linha redigida vira redaction_artifact" {
  RR_BODY="$YAML_CFG" rr_scenario ext cfg/app.yaml 4 "Unterminated string: the password value is never closed" \
    "line 4 has an unterminated string"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "refuted" and c["kp_check"]["kind"] == "redaction_artifact", c
assert c["evidence"] == "line 4 has an unterminated string", c
'
  rr_counters 0 1 0
}

@test "sintaxe: sem parser e sem redação, continua confirmada e o relatório diz que não checou" {
  RR_BODY="$YAML_CFG" rr_scenario local cfg/app.yaml 4 "Syntax error: unterminated string" "never closed"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "confirmed", c
assert c["kp_check"]["kind"] == "sintaxe_nao_checada" and ".yaml" in c["kp_check"]["reason"], c
assert c["evidence"] == "never closed", c
'
  rr_counters 0 0 1
}

@test "redação: alegação de segredo no código, na mesma linha, continua confirmada" {
  RR_BODY="$PY_OK" rr_scenario ext py/cfg.py 4 "Hardcoded password in the config" "the literal is in the source"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" 'assert doc["claims"][0]["verdict"] == "confirmed", doc["claims"][0]'
  rr_counters 0 0 0
}

@test "B1: nota do modelo com palavra de sintaxe não derruba um achado real (.py que compila)" {
  RR_BODY="$PY_OK" rr_scenario ext py/cfg.py 4 "Hardcoded database password" \
    "Confirmado: não é erro de sintaxe, é senha real (no unterminated string)"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
c = doc["claims"][0]
assert c["verdict"] == "confirmed" and "kp_check" not in c, c
assert c["evidence"].startswith("Confirmado: não é erro de sintaxe"), c
'
  rr_counters 0 0 0
}

@test "B1: achado real na linha redigida, sem parser (YAML), continua confirmado" {
  RR_BODY="$YAML_CFG" rr_scenario ext cfg/app.yaml 4 "Hardcoded database password" \
    "not a syntax error, real credential; the line is unclosed? no"
  [ "$status" -eq 0 ]
  grep -Fq "4|   password: [REDACTED:secret]" "$FAKE_ACP_LOG" # a linha chegou redigida
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" 'c = doc["claims"][0]; assert c["verdict"] == "confirmed" and "kp_check" not in c, c'
  rr_counters 0 0 0
}

# A5.45-12 (desenho 5.45, contrato 17, revisão de 03/dez): numa PR com um a.py que compila, o Estágio 2 alega
# duas vezes a.py:3 e o Estágio 3 confirma as duas. A alegação de SQL, com palavras de sintaxe no texto, fica
# confirmada; a de sintaxe vira falso_positivo_sintaxe. O comentário do PR é do cano: o teste confere o relatório.
PY_SQL=$'import sqlite3\ndef find(db, name):\n    return db.execute("SELECT * FROM users WHERE name = \'" + name + "\'")\n'

@test "A5.45-12: alegação de SQL com palavras de sintaxe fica confirmada; a de sintaxe sobre o a.py que compila é refutada" {
  RR_BODY="$PY_SQL" rr_scenario local a.py 3 \
    'SQL built by concatenation leaves an unclosed quote when name has an apostrophe, letting any user read all rows\nCLAIM|a.py:3|HIGH|SyntaxError at line 3 of a.py' \
    "confirmed by reading line 3"
  [ "$status" -eq 0 ]
  ra_validate "$RA_REPORT"
  ra_json "$RA_REPORT" '
by_text = {c["claim"]: c for c in doc["claims"]}
sql = by_text["SQL built by concatenation leaves an unclosed quote when name has an apostrophe, letting any user read all rows"]
syn = by_text["SyntaxError at line 3 of a.py"]
assert sql["verdict"] == "confirmed", sql
assert syn["verdict"] == "refuted" and syn["kp_check"]["kind"] == "falso_positivo_sintaxe", syn
assert doc["counters"]["confirmed"] == 1, doc["counters"]
assert len(doc["claims"]) == 2, doc["claims"]
'
  rr_counters 1 0 0
}
