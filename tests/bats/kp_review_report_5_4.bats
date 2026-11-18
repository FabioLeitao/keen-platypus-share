#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.4 (#464): o `--json-out` do kp-review-phased lista o que a revisão
# deixou de olhar (skipped_files, capped_claims), skipped_by_cap conta as alegações cortadas e o relatório
# e o comentário saem em UTF-8 válido nos dois transportes. Especificação: docs/desenho/5.4.md, seção
# "Especificação para a aceitação do QA" (A5.4-n). Épica kp-review-report (PR A, com a 5.5 e a 5.6).
#
# Pendente = `pendente 5.4 "#464" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
#
# O validador Go entra pelo comando go/kpreview/cmd/kp-phased-report-validate (desenho revisado em
# 2026-11-17), compilado sob demanda por ra_validate; A5.4-6 o usa, além de conferir nome e tipo dos campos.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

# --- A5.4-1: arquivos pulados no estágio 2 ------------------------------------------------------
a54_1() {
  ra_env_base acp
  export FAKE_ACP_CLAIMS="NO_CLAIMS"
  export KP_REVIEW_PHASED_MAX_FILE_BYTES=3000 KP_REVIEW_PHASED_MAX_FILES=1
  python3 -I -c 'print(("x" * 79 + "\n") * 100, end="")' >"$RA_REPO/a_big.txt"
  printf 'bin\000data\n' >"$RA_REPO/b_blob.bin"
  printf 'github.com/x/y v1.0.0 h1:abc=\n' >"$RA_REPO/go.sum"
  printf 'um\n' >"$RA_REPO/r1.txt"
  printf 'dois\n' >"$RA_REPO/r2.txt"
  ra_commit "head"
  ra_review_base
  [ "$status" -eq 0 ]
  # a ordem esperada é a do diff, como o git a lista
  git -C "$RA_REPO" diff --name-only HEAD~1 HEAD >"${BATS_TEST_TMPDIR}/difforder.txt"
  ra_json "$RA_REPORT" '
import os
want = {"a_big.txt": "max_file_bytes", "b_blob.bin": "binary", "go.sum": "lockfile", "r2.txt": "max_files"}
order = [l.strip() for l in open(sys.argv[2], encoding="utf-8") if l.strip() in want]
sf = doc["skipped_files"]
assert [i["path"] for i in sf] == order, "skipped_files fora da ordem do diff: %r" % sf
for i in sf:
    assert set(i) == {"path", "reason", "code"}, i
    assert i["code"] == want[i["path"]], i
    assert i["reason"].strip(), i
iso = [i if isinstance(i, str) else i.get("path", "") for i in doc["isolated_files"]]
assert not set(iso) & set(want), "arquivo pulado entrou em isolated_files: %r" % iso
assert "r1.txt" not in [i["path"] for i in sf], "r1.txt foi revisado e não deve constar"
' "${BATS_TEST_TMPDIR}/difforder.txt"
  # o motivo do JSON é o texto que o stdout já mostrava na seção skipped
  local path reason
  while IFS=$'\t' read -r path reason; do
    [[ "$output" == *"$path: $reason"* ]] || { echo "stdout não traz '$path: $reason'" >&2; return 1; }
  done < <(ra_json "$RA_REPORT" 'print("\n".join(i["path"] + "\t" + i["reason"] for i in doc["skipped_files"]))')
}

# --- A5.4-2: alegações cortadas pelo limite -----------------------------------------------------
# Três alegações numa resposta, limite 2. Gera $RA_REPORT.
a54_cap_scenario() {
  ra_env_pr acp
  export FAKE_ACP_CLAIMS='CLAIM|README.md:1|HIGH|claim-alfa\nCLAIM|README.md:1|MEDIUM|claim-beta\nCLAIM|README.md:1|LOW|claim-gama'
  export KP_REVIEW_PHASED_MAX_CLAIMS=2
  ra_review_pr
  [ "$status" -eq 0 ]
}

a54_2() {
  a54_cap_scenario
  ra_json "$RA_REPORT" '
cap = doc["capped_claims"]
assert doc["counters"]["skipped_by_cap"] == len(cap) and len(cap) >= 1, (doc["counters"], cap)
assert doc["counters"]["claims"] == len(doc["claims"]), "counters.claims deve continuar igual a len(claims)"
seen = {c["claim"] for c in doc["claims"]} | {c["claim"] for c in cap}
for t in ("claim-alfa", "claim-beta", "claim-gama"):
    assert t in seen, "alegação %s sumiu (nem em claims nem em capped_claims): %r" % (t, seen)
assert not ({c["claim"] for c in doc["claims"]} & {c["claim"] for c in cap}), "a mesma alegação em claims e em capped_claims"
for c in cap:
    assert c["cap"] in ("per_answer", "total"), c
    if c["cap"] == "per_answer":
        assert c.get("stage") and c.get("source_file"), c
'
}

# --- A5.4-3: UTF-8 válido nos dois transportes ---------------------------------------------------
# Alegação e evidência com acento e com um caractere de 4 bytes (bytes UTF-8 crus no teste).
a54_utf8_scenario() { # a54_utf8_scenario acp|exec
  ra_env_pr "$1"
  # sem second_opinion: os perfis do stub não têm família na tabela e a alegação sairia unverified (sem evidence)
  ra_matrix_from pr candidates validate refute
  export RA_EXPECT_CLAIM='valor não é validado 😀'
  export RA_EXPECT_EVIDENCE='evidência: não é 😀'
  local claims="CLAIM|README.md:1|HIGH|${RA_EXPECT_CLAIM}"
  local verdict="VERDICT|CONFIRMED|README.md:1|${RA_EXPECT_EVIDENCE}"
  if [ "$1" = acp ]; then
    export FAKE_ACP_CLAIMS="$claims" FAKE_ACP_VERDICT="$verdict"
  else
    export KP_ZERO_STUB_CLAIMS="$claims" KP_ZERO_STUB_VERDICT="$verdict" KP_ZERO_STUB_REFUTE="$verdict"
  fi
  ra_review_pr
  [ "$status" -eq 0 ]
}

a54_utf8_check() {
  ra_json "$RA_REPORT" '
import os
c = doc["claims"]
assert len(c) == 1, c
assert c[0]["claim"] == os.environb[b"RA_EXPECT_CLAIM"].decode("utf-8"), repr(c[0]["claim"])
assert c[0]["evidence"] == os.environb[b"RA_EXPECT_EVIDENCE"].decode("utf-8"), repr(c[0]["evidence"])
'
}

a54_3_acp() { a54_utf8_scenario acp; a54_utf8_check; }
a54_3_exec() { a54_utf8_scenario exec; a54_utf8_check; }

# --- A5.4-4: estágio 2 sem nenhuma chamada com sucesso -------------------------------------------
# skipped_by_cap lia lixo de pilha nesse caso: repete para pegar um valor que mude de uma execução a outra.
a54_4() {
  local i
  for i in 1 2 3 4 5; do
    ra_env_pr acp
    export KP_REVIEW_LADDER_PROFILES="local-a"
    export FAKE_ACP_FAIL_PROVIDER="local-a"
    ra_review_pr
    [ "$status" -eq 1 ]
    ra_json "$RA_REPORT" '
assert doc["counters"]["skipped_by_cap"] == 0, doc["counters"]
assert doc["capped_claims"] == [], doc.get("capped_claims")
'
  done
}

# --- A5.4-5: o comentário gerado do relatório também é UTF-8 válido ------------------------------
# Dois relatórios: um fabricado aqui, válido (isola o defeito do comentário), e o gerado pelo kp-review-phased.
a54_comment_check() { # a54_comment_check <relatório>
  local mode out
  for mode in summary finding; do
    out="${BATS_TEST_TMPDIR}/comment-${mode}.txt"
    if [ "$mode" = summary ]; then
      "$KP_BIN/kp-code-review-pr-comment" --from-report "$1" --summary --dry-run >"$out" 2>"$out.err"
    else
      "$KP_BIN/kp-code-review-pr-comment" --from-report "$1" --finding claim-1 --dry-run >"$out" 2>"$out.err"
    fi
    # a evidência só aparece no --finding; o --summary traz a alegação (o texto do comentário não muda)
    python3 -I -c '
import os, sys
txt = open(sys.argv[1], "rb").read().decode("utf-8")  # estrito: byte inválido derruba
assert os.environb[b"RA_EXPECT_CLAIM"].decode("utf-8") in txt, "texto da alegação ausente ou deformado: " + sys.argv[1]
if sys.argv[2] == "finding":
    assert os.environb[b"RA_EXPECT_EVIDENCE"].decode("utf-8") in txt, "texto da evidência ausente ou deformado: " + sys.argv[1]
' "$out" "$mode"
  done
}

a54_5() {
  ra_env_pr acp
  export RA_EXPECT_CLAIM='valor não é validado 😀'
  export RA_EXPECT_EVIDENCE='evidência: não é 😀'
  # relatório válido (ASCII com \u), sem passar pelo kp-review-phased
  python3 -I -c '
import json, os, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
doc["claims"][0]["claim"] = os.environb[b"RA_EXPECT_CLAIM"].decode("utf-8")
doc["claims"][0]["evidence"] = os.environb[b"RA_EXPECT_EVIDENCE"].decode("utf-8")
json.dump(doc, open(sys.argv[2], "w", encoding="utf-8"), ensure_ascii=True)
' "$KP_ROOT/fpc/tests/testdata/phased_report_pr_comment.json" "${BATS_TEST_TMPDIR}/valid-report.json"
  a54_comment_check "${BATS_TEST_TMPDIR}/valid-report.json"
  # e o relatório que o próprio kp-review-phased gera
  a54_utf8_scenario acp
  a54_comment_check "$RA_REPORT"
}

# --- A5.4-6: compatibilidade ---------------------------------------------------------------------
a54_6() {
  a54_cap_scenario
  ra_shape_check "$RA_REPORT"
  ra_validate "$RA_REPORT"
  # e o contrato novo, no mesmo relatório
  ra_json "$RA_REPORT" '
assert doc["counters"]["skipped_by_cap"] == len(doc["capped_claims"]), (doc["counters"], doc.get("capped_claims"))
'
}

@test "A5.4-1: arquivos pulados (lockfile, binario, grande, acima do limite) em skipped_files, fora de isolated_files" {
  verifica a54_1
}

@test "A5.4-2: skipped_by_cap = len(capped_claims) e nenhuma alegação some" {
  verifica a54_2
}

@test "A5.4-3 (acp): relatório UTF-8 válido, com acento e caractere de 4 bytes preservados" {
  verifica a54_3_acp
}

@test "A5.4-3 (exec, o defeito da #462): relatório UTF-8 válido, com acento e caractere de 4 bytes preservados" {
  verifica a54_3_exec
}

@test "A5.4-4: estágio 2 sem chamada com sucesso dá skipped_by_cap 0 e capped_claims vazio, sempre" {
  verifica a54_4
}

@test "A5.4-5: kp-code-review-pr-comment --from-report (--summary e --finding) sai em UTF-8 válido, com os textos exatos" {
  verifica a54_5
}

@test "A5.4-6: campos já existentes mantêm nome e tipo e o contrato novo vale no mesmo relatório" {
  verifica a54_6
}
