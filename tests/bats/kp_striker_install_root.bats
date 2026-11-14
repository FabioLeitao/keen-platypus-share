#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 2.1 (#447): kp-striker falha fechado sem raiz de instalação
# válida. Especificação: docs/desenho/2.1.md, seção "Especificação para a aceitação do QA" (A2.1-n).
# Formato bats (e não Go) porque o desenho pede o binário compilado chamado como processo e o
# repo já testa binários Go assim (kp_baseline.bats, kp_code_security.bats).
#
# Pendente = `pendente 2.1 "#447" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo` (se continuar pendente e o corpo passar, o teste falha: XPASS estrito).
# Os "controles" (A2.1-5, A2.1-6, x1) já passam hoje e provam o dublê; ficam sem marca.

load test_helper
load striker_accept_helper

setup_file() { sa_setup_file; }

# Ambiente comum: KP_RUN_NO_OTEL=1 (sa_world), PATH restrito, cwd hostil, HOME/TMPDIR próprios.

# KP_REPO_ROOT e KP_ACP_BIN ausentes (ou KP_REPO_ROOT = $1): recusa com 2, sem efeito colateral.
a21_sem_raiz() {
  sa_world
  if [ "$#" -gt 0 ]; then sa_setenv KP_REPO_ROOT "$1"; fi
  sa_exec 127.0.0.1
  sa_expect_rc 2
  sa_expect_err_has KP_REPO_ROOT
  sa_expect_out_empty
  sa_expect_sentinels ""
  sa_expect_tmpdir_empty
}

a21_3() {
  sa_world
  sa_acp_flow "kp-health --target 127.0.0.1"
  sa_setenv KP_ACP_BIN "$SA_ACP"
  sa_exec 127.0.0.1
  sa_expect_rc 2
  sa_expect_err_has KP_REPO_ROOT
  sa_expect_out_empty
  sa_expect_sentinels ""
  sa_expect_tmpdir_empty
}

# KP_ACP_BIN=$1 (inválido) com raiz absoluta válida.
a21_acp_invalido() {
  sa_world
  sa_setenv KP_REPO_ROOT "$SA_INSTALL"
  sa_setenv KP_ACP_BIN "$1"
  sa_exec 127.0.0.1
  sa_expect_rc 2
  sa_expect_err_has KP_ACP_BIN
  sa_expect_out_empty
  sa_expect_sentinels ""
  sa_expect_tmpdir_empty
}

a21_5() {
  sa_world
  sa_acp_flow "kp-health --target 127.0.0.1"
  sa_setenv KP_REPO_ROOT "$SA_INSTALL"
  sa_setenv KP_ACP_BIN "$SA_ACP"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_sentinels "acp-iniciou instalado.kp-health"
  sa_expect_sentinel_args instalado.kp-health --target 127.0.0.1
}

a21_6() {
  sa_world
  sa_exec --help
  sa_expect_rc 0
  sa_expect_out_has "uso: kp-striker"
}

# Revisão 1 (kp-redact): striker chamado pelo nome, instalação sem/com bin/kp-redact, nenhum
# kp-redact no PATH, cwd hostil com bin/kp-redact. Fluxo sem ferramenta, duas fases citando o alvo.
a21_redact_base() {
  sa_world
  SA_BYNAME=1
  sa_acp_flow
  sa_setenv KP_REPO_ROOT "$SA_INSTALL"
  sa_setenv KP_ACP_BIN "$SA_ACP"
}

a21_7() {
  a21_redact_base
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_err_has "kp-redact não encontrado"
  [ ! -e "$SA_SENT/hostil.kp-redact" ] || sa_fail "o bin/kp-redact do cwd hostil rodou"
}

a21_8() {
  a21_redact_base
  sa_fake_script "$SA_INSTALL/bin/kp-redact" "touch '$SA_SENT/instalado.kp-redact'
cat"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  [ -e "$SA_SENT/instalado.kp-redact" ] || sa_fail "o bin/kp-redact da instalação não rodou"
  [ ! -e "$SA_SENT/hostil.kp-redact" ] || sa_fail "o bin/kp-redact do cwd hostil rodou"
  sa_expect_out_has "Modelo de ameaça para 127.0.0.1"
}

# A ordem dos passos 1-4 é contrato: alvo inválido sai com 2 pela mensagem de alvo, não pela de raiz.
a21_x1() {
  sa_world
  sa_exec "not a target"
  sa_expect_rc 2
  if grep -qF KP_REPO_ROOT "$SA_ERRF"; then sa_fail "o erro de alvo deve vir antes do de raiz"; fi
  sa_expect_sentinels ""
}

@test "A2.1-1: sem KP_REPO_ROOT nem KP_ACP_BIN sai 2, sem efeitos e sem executar o cwd hostil" {
  verifica a21_sem_raiz
}

@test "A2.1-2a: KP_REPO_ROOT='.' sai 2, sem efeitos" {
  verifica a21_sem_raiz "."
}

@test "A2.1-2b: KP_REPO_ROOT='rel/dir' sai 2, sem efeitos" {
  verifica a21_sem_raiz "rel/dir"
}

@test "A2.1-2c: KP_REPO_ROOT só com espaços sai 2, sem efeitos" {
  verifica a21_sem_raiz "   "
}

@test "A2.1-3: sem KP_REPO_ROOT e com KP_ACP_BIN absoluto sai 2 antes de o dublê pedir bin/kp-health do cwd" {
  verifica a21_3
}

@test "A2.1-4: KP_REPO_ROOT absoluto e KP_ACP_BIN relativo sai 2 e nunca executa o go/kp-acp/kp-acp do cwd" {
  verifica a21_acp_invalido "go/kp-acp/kp-acp"
}

@test "A2.1-5 (controle positivo): instalação válida roda o bin/kp-health instalado e nada do cwd hostil" {
  verifica a21_5
}

@test "A2.1-6: --help sem KP_REPO_ROOT sai 0 e mostra o uso" {
  verifica a21_6
}

# --- extras dentro do contrato (não estão na lista A2.1 do desenho) ---

@test "A2.1-x1 (ordem do contrato): alvo inválido sem KP_REPO_ROOT sai 2 pela mensagem de alvo, não pela de raiz" {
  verifica a21_x1
}

@test "A2.1-x2 (decisão 3 do PM): KP_ACP_BIN com nome simples ('kp-acp') é recusado com 2" {
  verifica a21_acp_invalido "kp-acp"
}

# --- revisão 1 do desenho (B1: resolução do kp-redact pela raiz validada) ---

@test "A2.1-7: sem bin/kp-redact na instalação e sem kp-redact no PATH, sai 0 avisando e nunca roda o kp-redact do cwd" {
  verifica a21_7
}

@test "A2.1-8 (controle positivo): bin/kp-redact da instalação roda (antes do PATH), o do cwd não, e a saída da fase 1 sai redigida" {
  verifica a21_8
}
