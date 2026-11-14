#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 2.3 (#456): kp-striker recusa LYNX_BIN e KP_OTEL_BIN relativos.
# Especificação: docs/desenho/2.3.md, seção "Especificação para a aceitação do QA" (A2.3-n), com a
# preparação do desenho 2.1 (binário copiado, HOME/TMPDIR/PATH próprios, KP_REPO_ROOT absoluto numa
# instalação temporária, KP_ACP_BIN absoluto no dublê). O cwd hostil tem bin/kp-otel e latent-lynx
# executáveis que, se rodarem, gravam $SA_SENT/hostil.<nome>. Formato bats pelo mesmo motivo da 2.1.
#
# KP_RUN_NO_OTEL fica NÃO definido nos casos de otel (sa_unsetenv); o caso A2.3-2b o define.
#
# Pendente = `pendente 2.3 "#456" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo`. Os controles (A2.3-4 e A2.3-x1) já passam hoje e ficam sem marca.

load test_helper
load striker_accept_helper

setup_file() { sa_setup_file; }

# a23_base: mundo com instalação válida e dublê completo (sem pedir ferramenta); KP_RUN_NO_OTEL ausente.
a23_base() {
  sa_world
  sa_acp_flow
  sa_setenv KP_REPO_ROOT "$SA_INSTALL"
  sa_setenv KP_ACP_BIN "$SA_ACP"
  sa_unsetenv KP_RUN_NO_OTEL
}

# a23_recusa VAR VALOR [no-otel]: VAR relativa → sai 2 antes de qualquer efeito.
a23_recusa() {
  a23_base
  sa_setenv "$1" "$2"
  if [ "${3:-}" = "no-otel" ]; then sa_setenv KP_RUN_NO_OTEL 1; fi
  sa_exec 127.0.0.1
  sa_expect_rc 2
  sa_expect_err_has "$1"
  sa_expect_out_empty
  sa_expect_sentinels ""
  sa_expect_tmpdir_empty
}

a23_4() {
  a23_base
  sa_fake_script "$BATS_TEST_TMPDIR/lynx-instalado/latent-lynx" "cat >/dev/null
touch '$SA_SENT/lynx-instalado'"
  sa_setenv LYNX_BIN "$BATS_TEST_TMPDIR/lynx-instalado/latent-lynx"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_sentinels "acp-iniciou lynx-instalado"
}

# KP_OTEL_BIN absoluto mas não executável (arquivo 0644), com <raiz>/bin/kp-otel executável.
a23_5() {
  a23_base
  printf '#!/bin/sh\ntouch %s/otel-abs-nao-exec\n' "'$SA_SENT'" >"$BATS_TEST_TMPDIR/otel-nao-exec"
  chmod 0644 "$BATS_TEST_TMPDIR/otel-nao-exec"
  sa_fake_script "$SA_INSTALL/bin/kp-otel" "touch '$SA_SENT/otel-raiz'"
  sa_setenv KP_OTEL_BIN "$BATS_TEST_TMPDIR/otel-nao-exec"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_err_has KP_OTEL_BIN
  sa_expect_sentinels "acp-iniciou"
}

# KP_OTEL_BIN absoluto e inexistente: nada de cair em silêncio para <raiz>/bin/kp-otel.
a23_5b() {
  a23_base
  sa_fake_script "$SA_INSTALL/bin/kp-otel" "touch '$SA_SENT/otel-raiz'"
  sa_setenv KP_OTEL_BIN "$BATS_TEST_TMPDIR/nao-existe/kp-otel"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_sentinels "acp-iniciou"
}

# Revisão 1 (B2): sem KP_RUN_NO_OTEL e sem KP_OTEL_BIN, o envelope usa <raiz>/bin/kp-otel; com
# KP_ACP_BIN/LYNX_BIN relativo ele NÃO pode rodar (a validação vem antes de qualquer efeito).
a23_6() {
  a23_base
  sa_fake_script "$SA_INSTALL/bin/kp-otel" "touch '$SA_SENT/instalado.kp-otel'
while [ \"\$#\" -gt 0 ] && [ \"\$1\" != \"--\" ]; do shift; done
shift
exec \"\$@\""
  sa_setenv "$1" "$2"
  sa_exec 127.0.0.1
  sa_expect_rc 2
  sa_expect_err_has "$1"
  sa_expect_out_empty
  sa_expect_sentinels ""
  sa_expect_tmpdir_empty
}

# Controle: KP_OTEL_BIN absoluto e executável continua sendo usado (o fake não reexecuta o striker).
a23_x1() {
  a23_base
  sa_fake_script "$BATS_TEST_TMPDIR/otel-ok/kp-otel" "touch '$SA_SENT/otel-abs'"
  sa_setenv KP_OTEL_BIN "$BATS_TEST_TMPDIR/otel-ok/kp-otel"
  sa_exec 127.0.0.1
  sa_expect_rc 0
  sa_expect_sentinels "otel-abs"
}

@test "A2.3-1: KP_OTEL_BIN='bin/kp-otel' sai 2 e o envelope otel do main() não executa o kp-otel do cwd" {
  verifica a23_recusa KP_OTEL_BIN "bin/kp-otel"
}

@test "A2.3-2a: KP_OTEL_BIN='./bin/kp-otel' sai 2, sem efeitos" {
  verifica a23_recusa KP_OTEL_BIN "./bin/kp-otel"
}

@test "A2.3-2b: KP_OTEL_BIN relativo com KP_RUN_NO_OTEL=1 também sai 2 (uma regra só)" {
  verifica a23_recusa KP_OTEL_BIN "bin/kp-otel" no-otel
}

@test "A2.3-3a: LYNX_BIN='latent-lynx' sai 2 e o dublê do kp-acp nem inicia" {
  verifica a23_recusa LYNX_BIN "latent-lynx"
}

@test "A2.3-3b: LYNX_BIN='./latent-lynx' sai 2 e nunca executa o latent-lynx do cwd" {
  verifica a23_recusa LYNX_BIN "./latent-lynx"
}

@test "A2.3-4 (controle): LYNX_BIN absoluto executa o lynx instalado e não o do cwd" {
  verifica a23_4
}

@test "A2.3-5: KP_OTEL_BIN absoluto e não executável roda sem envelope, avisa em stderr e não cai para <raiz>/bin/kp-otel" {
  verifica a23_5
}

# --- extras dentro do contrato (não estão na lista A2.3 do desenho) ---

@test "A2.3-5b: KP_OTEL_BIN absoluto e inexistente roda sem envelope e não cai para <raiz>/bin/kp-otel" {
  verifica a23_5b
}

@test "A2.3-x1 (controle): KP_OTEL_BIN absoluto e executável continua sendo o envelope escolhido" {
  verifica a23_x1
}

# --- revisão 1 do desenho (B2: o envelope otel decide pela validação de instalação) ---

@test "A2.3-6a: KP_ACP_BIN relativo, sem KP_RUN_NO_OTEL nem KP_OTEL_BIN, sai 2 sem rodar o <raiz>/bin/kp-otel" {
  verifica a23_6 KP_ACP_BIN "go/kp-acp/kp-acp"
}

@test "A2.3-6b: LYNX_BIN relativo, sem KP_RUN_NO_OTEL nem KP_OTEL_BIN, sai 2 sem rodar o <raiz>/bin/kp-otel" {
  verifica a23_6 LYNX_BIN "latent-lynx"
}
