#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 5.12 (#475): a tabela de famílias ausente, ilegível ou inválida faz toda
# entrada do kp-review-phased (PR, --base, issue e portas) recusar antes de qualquer chamada ao modelo, com
# saída 1, o caminho procurado e o motivo. Especificação: docs/desenho/5.12.md, seção "Especificação para a
# aceitação do QA" (A5.12-n). Épico kp-review-hardening (uma PR só, com a 5.11 e a 5.13).
#
# Pendente = `pendente 5.12 "#475" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
# Controles que já passam hoje e entram como `verifica`, nunca pendentes: A5.12-1 e A5.12-8.
#
# Caixa-preta: o teste só chama os binários como processos. A "instalação sem tabela" é uma raiz falsa
# (premissa da sonda de 2026-11-17): F/bin vazio, F/templates/kp-review-phased/{pr,base}.json copiados,
# F/skills e F/go como links para os do repositório, e KP_BIN/KP_ROOT apontados para F só no processo que
# roda o bin/kp-review-phased real. A tabela do repositório nunca é movida nem editada (os bats rodam em
# paralelo). Perfil único `auto-loc` (127.0.0.1, model auto) em KP_REVIEW_LADDER_PROFILES, sem
# --allow-external-tier.
#
# Fora do que dá para testar de fora: "nenhum processo do harness, do gh etc." é conferido pelo log do fake
# ACP (prompt), pelo KP_GH_STUB_LOG, por uma marca do kp-recon e pelo $RA_REPORT que não é criado; a trava
# do RunLadder (contrato 4, D5.12-7) só aparece de fora como o efeito já coberto aqui (a recusa na entrada
# impede a escada de rodar), então é do teste de unidade FPC. O consentimento com a tabela íntegra está no
# A5.5-4.

load test_helper
load review_accept_helper

setup_file() {
  ra_setup_file
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-issue-prep" && go build -o "${BATS_FILE_TMPDIR}/kp-issue-prep" .)
}

PROV_AUTO_LOC='{"providers":[{"name":"auto-loc","baseUrl":"http://127.0.0.1:8092/v1","model":"auto","active":true}]}'
CAND_MATRIX='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'

# Cenário comum: um perfil só (auto-loc) e a matriz de um estágio por arquivo.
ft_common() { # ft_common <pr|base>
  ra_env_"$1" acp
  ra_providers "$PROV_AUTO_LOC"
  export KP_REVIEW_LADDER_PROFILES=auto-loc
  ra_matrix "$CAND_MATRIX"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
}

# Raiz falsa da instalação em $FT_ROOT. $1 = ok (cópia da tabela versionada) | ausente | <texto literal da tabela>.
ft_install() {
  FT_ROOT="${BATS_TEST_TMPDIR}/inst"
  rm -rf "$FT_ROOT"
  mkdir -p "$FT_ROOT/bin" "$FT_ROOT/templates/kp-review-phased"
  # todas as matrizes (pr, base, ports, ...): a das portas e a da issue também são lidas da instalação
  local m
  for m in "$KP_ROOT/templates/kp-review-phased/"*.json; do
    [ "$(basename "$m")" = "model-families.json" ] || cp "$m" "$FT_ROOT/templates/kp-review-phased/"
  done
  ln -s "$KP_ROOT/skills" "$FT_ROOT/skills"
  ln -s "$KP_ROOT/go" "$FT_ROOT/go"
  FT_TABLE="$FT_ROOT/templates/kp-review-phased/model-families.json"
  case "$1" in
    ok) cp "$KP_ROOT/templates/kp-review-phased/model-families.json" "$FT_TABLE" ;;
    ausente) ;;
    *) printf '%s' "$1" >"$FT_TABLE" ;;
  esac
}

# O bin/kp-review-phased REAL, com a raiz da instalação em $FT_ROOT (stderr separado em $stderr).
ft_pr() {
  KP_BIN="$FT_ROOT/bin" KP_ROOT="$FT_ROOT" LC_ALL=C run --separate-stderr timeout 120 \
    "$REAL_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$RA_REPORT" "$@"
}

ft_base() {
  local p
  p="${BATS_FILE_TMPDIR}/stubs-no-gh:${REAL_BIN}:$(printf '%s' "$PATH" | tr ':' '\n' | grep -Fv "${KP_STUB_PATH}" | paste -sd: -)"
  PATH="$p" KP_BIN="$FT_ROOT/bin" KP_ROOT="$FT_ROOT" LC_ALL=C run --separate-stderr timeout 120 \
    "$REAL_BIN/kp-review-phased" --base HEAD~1 --repo DataBoar/example --json-out "$RA_REPORT" "$@"
}

ft_base_repo() { # um commit a revisar sobre a base de ra_env_base
  printf 'linha nova\n' >"$RA_REPO/b.txt"
  ra_commit "head"
}

ft_no_prompt() { [ "$(ra_flog prompt 0 count)" -eq 0 ]; }

ft_refusal() { # ft_refusal <motivo>: saída 1, mensagem com o caminho e o motivo, nada chamado, sem relatório
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"tabela de famílias $1"* ]]
  [[ "$stderr" == *"$FT_TABLE"* ]]
  [[ "$stderr" == *"nenhuma chamada ao modelo"* ]]
  ft_no_prompt
  [ ! -e "$RA_REPORT" ]
}

REAL_BIN="$(cd "$(dirname "${BATS_TEST_FILENAME}")/../../bin" && pwd)"

# --- A5.12-1 (P1, controle): tabela íntegra, o auto em localhost sem consentimento é externo --------
a512_1() {
  ft_common pr
  ft_install ok
  ft_pr
  ft_no_prompt
  [[ "$output$stderr" == *"auto-loc: pulado (egress externo não autorizado)"* ]]
}

# --- A5.12-2 (P2, PR): sem a tabela -------------------------------------------------------------
a512_2() {
  ft_common pr
  ft_install ausente
  ft_pr
  ft_refusal "ausente na instalação do KP:"
  [ ! -s "$KP_GH_STUB_LOG" ]
}

# --- A5.12-3 (P3, PR): tabela = `{` -------------------------------------------------------------
a512_3() {
  ft_common pr
  ft_install '{'
  ft_pr
  ft_refusal "inválida (JSON inválido)"
  [ ! -s "$KP_GH_STUB_LOG" ]
  [[ "$output$stderr" != *"tabela de famílias: "* ]]
}

# --- A5.12-4: lista vazia ----------------------------------------------------------------------
a512_4() {
  ft_common pr
  ft_install '{"schema":1,"families":[]}'
  ft_pr
  ft_refusal "inválida (families vazia)"
}

# --- A5.12-5: o P2 e o P3 no modo --base -------------------------------------------------------
a512_5() {
  local caso
  for caso in ausente '{'; do
    ft_common base
    ft_base_repo
    ft_install "$caso"
    ft_base
    if [ "$caso" = "ausente" ]; then
      ft_refusal "ausente na instalação do KP:"
    else
      ft_refusal "inválida (JSON inválido)"
      [[ "$output$stderr" != *"tabela de famílias: "* ]]
    fi
  done
}

# --- A5.12-6: kp-validate-phased (as duas metades) ---------------------------------------------
ft_ports_env() {
  ra_env_common
  ra_env_acp
  ra_providers "$PROV_AUTO_LOC"
  export KP_REVIEW_LADDER_PROFILES=auto-loc
  FT_STUBS="${BATS_TEST_TMPDIR}/ports-stubs"
  FT_RECON_MARK="${BATS_TEST_TMPDIR}/recon.ran"
  mkdir -p "$FT_STUBS"
  rm -f "$FT_RECON_MARK"
  cat >"$FT_STUBS/kp-recon" <<EOF
#!/bin/sh
echo ran >"$FT_RECON_MARK"
printf '22/tcp open ssh\n'
exit 0
EOF
  chmod +x "$FT_STUBS/kp-recon"
  export KP_RECON_BIN="$FT_STUBS/kp-recon"
}

a512_6a() { # a instalação do repositório, auto-loc: nada vai ao modelo
  ft_ports_env
  PATH="$FT_STUBS:$PATH" LC_ALL=C run --separate-stderr timeout 120 "$REAL_BIN/kp-validate-phased" lab.example
  ft_no_prompt
  [[ "$output$stderr" == *"pulado (egress externo não autorizado)"* ]]
}

a512_6b() { # raiz falsa sem tabela: recusa, e o kp-recon nem roda
  ft_ports_env
  ft_install ausente
  PATH="$FT_STUBS:$PATH" KP_BIN="$FT_ROOT/bin" KP_ROOT="$FT_ROOT" LC_ALL=C run --separate-stderr timeout 120 \
    "$REAL_BIN/kp-validate-phased" lab.example
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"tabela de famílias ausente na instalação do KP:"* ]]
  [[ "$stderr" == *"$FT_TABLE"* ]]
  ft_no_prompt
  [ ! -e "$FT_RECON_MARK" ]
}

# --- A5.12-7: kp-issue-triage -----------------------------------------------------------------
a512_7() {
  ft_common pr
  unset KP_REVIEW_MATRIX # a matriz da issue é a da instalação (issue.json), não a de candidatos por arquivo
  export KP_GH_STUB_ISSUE_BODY='check `README.md` please'
  export KP_ISSUE_PREP_BIN="${BATS_FILE_TMPDIR}/kp-issue-prep"
  ft_install ausente
  # o checkout revisado (KP_REVIEW_ROOT; sem ele o root seria a instalação, que aqui não é git): um repositório
  # descartável com origin DataBoar/keen-platypus
  local co="${BATS_TEST_TMPDIR}/issue-co"
  mkdir -p "$co"
  printf 'x\n' >"$co/README.md"
  git -C "$co" init -q
  git -C "$co" config user.email qa@exemplo.com
  git -C "$co" config user.name qa
  git -C "$co" add -A
  git -C "$co" commit -q -m init
  git -C "$co" remote add origin https://github.com/DataBoar/keen-platypus.git
  export KP_REVIEW_ROOT="$co"
  KP_BIN="$FT_ROOT/bin" KP_ROOT="$FT_ROOT" LC_ALL=C run --separate-stderr timeout 120 \
    "$REAL_BIN/kp-issue-triage" --issue 1 --repo DataBoar/keen-platypus
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"tabela de famílias ausente na instalação do KP:"* ]]
  [[ "$stderr" == *"$FT_TABLE"* ]]
  ft_no_prompt
}

# --- A5.12-8 (--version, controle): é a pré-checagem do cano; não lê a tabela --------------------
a512_8() {
  ft_common pr
  ft_install ausente
  KP_BIN="$FT_ROOT/bin" KP_ROOT="$FT_ROOT" LC_ALL=C run --separate-stderr timeout 60 \
    "$REAL_BIN/kp-review-phased" --version
  [ "$status" -eq 0 ]
  [[ "$output" == "kp-build "* ]]
}

@test "A5.12-1 (controle): tabela íntegra, o auto em localhost sem consentimento é pulado e nenhum prompt sai" {
  verifica a512_1
}

@test "A5.12-2: PR sem a tabela na instalação recusa com saída 1, o caminho e nenhuma chamada" {
  verifica a512_2
}

@test "A5.12-3: PR com a tabela '{' recusa (JSON inválido) e não loga 'tabela de famílias: '" {
  verifica a512_3
}

@test "A5.12-4: tabela com families vazia recusa" {
  verifica a512_4
}

@test "A5.12-5: --base com a tabela ausente e com '{' recusa antes de qualquer chamada" {
  verifica a512_5
}

@test "A5.12-6a: kp-validate-phased com a instalação íntegra e o auto em localhost não manda prompt" {
  verifica a512_6a
}

@test "A5.12-6b: kp-validate-phased sem a tabela recusa antes do kp-recon" {
  verifica a512_6b
}

@test "A5.12-7: kp-issue-triage sem a tabela recusa antes de qualquer chamada" {
  verifica a512_7
}

@test "A5.12-8 (controle): --version sai 0 e imprime kp-build mesmo sem a tabela" {
  verifica a512_8
}
