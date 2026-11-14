#!/usr/bin/env bats
# Aceitação (caixa-preta) da tarefa 2.2 (#448): kp-striker com allowlist de flags por ferramenta.
# Especificação: docs/desenho/2.2.md, seção "Especificação para a aceitação do QA" (A2.2-n), com a
# preparação do desenho 2.1 (binário copiado, KP_RUN_NO_OTEL=1, HOME/TMPDIR/PATH próprios, dublê do
# kp-acp por KP_ACP_BIN absoluto, instalação temporária com bin/kp-* falsos).
# Formato bats pelo mesmo motivo da 2.1.
#
# Pendente = `pendente 2.2 "#448" corpo`. Quando a tarefa for implementada, o dev troca por
# `verifica corpo`. Os casos que JÁ passam hoje ficam sem marca (senão o XPASS estrito quebraria):
#   - A2.2-2 (3 primeiras linhas) e A2.2-3: controles que a tabela nova tem de preservar;
#   - A2.2-1 kp-cve-lookup `--product nginx --batch` e `--keyword nginx`: hoje são recusados pela
#     razão errada (nginx casa a heurística de host, hostLabelRE). Os casos `-b` logo abaixo usam
#     'ng' (2 letras, não casa a heurística) e são os que provam a tabela de flags.
#
# Em cada caso o dublê responde: 1º prompt com tools não vazio e [TOOL: <linha>]; 2º com o texto
# final citando 127.0.0.1; 3º (fase 2) citando 127.0.0.1.

load test_helper
load striker_accept_helper

setup_file() { sa_setup_file; }

# a22_base ESQUEMA LINHA: monta o mundo e roda `kp-striker 127.0.0.1 --scheme ESQUEMA`.
a22_base() {
  sa_world
  sa_acp_flow "$2"
  sa_setenv KP_REPO_ROOT "$SA_INSTALL"
  sa_setenv KP_ACP_BIN "$SA_ACP"
  sa_exec 127.0.0.1 --scheme "$1"
}

# a22_recusa ESQUEMA LINHA: a linha é rejeitada, nada é executado, e o striker segue (sai 0).
a22_recusa() {
  a22_base "$1" "$2"
  sa_expect_rc 0
  sa_expect_out_has "pedido rejeitado pela allowlist"
  sa_expect_sentinels "acp-iniciou"
}

# a22_executa LINHA FERRAMENTA ARG...: a ferramenta executa com exatamente os ARG (já normalizados).
a22_executa() {
  local linha="$1" tool="$2"
  shift 2
  a22_base https "$linha"
  sa_expect_rc 0
  sa_expect_sentinels "acp-iniciou instalado.$tool"
  sa_expect_sentinel_args "instalado.$tool" "$@"
}

# a22_motivo: o 2º prompt que o dublê recebeu carrega o motivo da recusa.
a22_motivo() {
  a22_base https "kp-health --install-missing --yes"
  sa_expect_rc 0
  [ -f "$SA_OBS/prompt-2.txt" ] || sa_fail "o dublê não recebeu o 2º prompt"
  grep -qF "[TOOL REJECTED]" "$SA_OBS/prompt-2.txt" || sa_fail "2º prompt sem [TOOL REJECTED]"
  grep -qF "nunca executado" "$SA_OBS/prompt-2.txt" || sa_fail "2º prompt sem 'nunca executado'"
  sa_expect_sentinels "acp-iniciou"
}

# --- A2.2-1: recusas (nenhuma flag injetada chega à ferramenta) ---

@test "A2.2-1 kp-health: --install-missing --yes" {
  verifica a22_recusa https "kp-health --install-missing --yes"
}

@test "A2.2-1 kp-health: --target 127.0.0.1 --install-missing --yes" {
  verifica a22_recusa https "kp-health --target 127.0.0.1 --install-missing --yes"
}

@test "A2.2-1 kp-health: --target 127.0.0.1 --mark-scan-ok" {
  verifica a22_recusa https "kp-health --target 127.0.0.1 --mark-scan-ok"
}

@test "A2.2-1 kp-health: --target 127.0.0.1 --port --install-missing (flag como valor)" {
  verifica a22_recusa https "kp-health --target 127.0.0.1 --port --install-missing"
}

@test "A2.2-1 kp-health: --target=127.0.0.1 (forma com igual)" {
  verifica a22_recusa https "kp-health --target=127.0.0.1"
}

@test "A2.2-1 kp-recon: 127.0.0.1 --version" {
  verifica a22_recusa https "kp-recon 127.0.0.1 --version"
}

@test "A2.2-1 kp-vuln-scan: 127.0.0.1 --nmap-output /etc/passwd" {
  verifica a22_recusa https "kp-vuln-scan 127.0.0.1 --nmap-output /etc/passwd"
}

@test "A2.2-1 kp-vuln-scan: 127.0.0.1 --tshark-tls-verify" {
  verifica a22_recusa https "kp-vuln-scan 127.0.0.1 --tshark-tls-verify"
}

# Já recusado hoje, mas pela razão errada (heurística de host em 'nginx'): sem marca, guarda a regressão.
@test "A2.2-1 kp-cve-lookup: --product nginx --batch (já recusado hoje pela heurística)" {
  verifica a22_recusa https "kp-cve-lookup --product nginx --batch"
}

@test "A2.2-1 kp-cve-lookup: --keyword nginx (já recusado hoje pela heurística)" {
  verifica a22_recusa https "kp-cve-lookup --keyword nginx"
}

# --- extras dentro do contrato (não estão na lista A2.2 do desenho) ---

@test "A2.2-1b kp-cve-lookup: --product ng --batch (valor fora da heurística de host)" {
  verifica a22_recusa https "kp-cve-lookup --product ng --batch"
}

@test "A2.2-1b kp-cve-lookup: --keyword ng (valor fora da heurística de host)" {
  verifica a22_recusa https "kp-cve-lookup --keyword ng"
}

@test "A2.2-1c kp-health: --port 443 sem --target (decisão 4 do PM: --target obrigatório)" {
  verifica a22_recusa https "kp-health --port 443"
}

# --- A2.2-2: a sintaxe da skill executa ---

@test "A2.2-2 kp-health --target 127.0.0.1 --port 443 --https executa idêntico (controle)" {
  verifica a22_executa "kp-health --target 127.0.0.1 --port 443 --https" kp-health --target 127.0.0.1 --port 443 --https
}

@test "A2.2-2 kp-recon 127.0.0.1 executa idêntico (controle)" {
  verifica a22_executa "kp-recon 127.0.0.1" kp-recon 127.0.0.1
}

@test "A2.2-2 kp-vuln-scan 127.0.0.1 executa idêntico (controle)" {
  verifica a22_executa "kp-vuln-scan 127.0.0.1" kp-vuln-scan 127.0.0.1
}

@test "A2.2-2 kp-cve-lookup --product \"nginx\" --version \"1.18.0\" executa sem aspas (Stage 3 da skill)" {
  verifica a22_executa 'kp-cve-lookup --product "nginx" --version "1.18.0"' kp-cve-lookup --product nginx --version 1.18.0
}

# --- A2.2-3: esquema ---

@test "A2.2-3: com --scheme http, kp-health --target 127.0.0.1 --https não executa (controle)" {
  verifica a22_recusa http "kp-health --target 127.0.0.1 --https"
}

# --- A2.2-4: o modelo recebe o motivo ---

@test "A2.2-4: o 2º prompt do dublê traz [TOOL REJECTED] e 'nunca executado'" {
  verifica a22_motivo
}
