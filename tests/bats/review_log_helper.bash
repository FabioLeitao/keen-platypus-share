# Helper dos testes de ACEITAÇÃO (caixa-preta) das tarefas 5.28 (#504) e 5.27 (#503): log por execução
# (`--log-dir`), recusa com motivo enumerado, tier-0 opcional e as correções da revisão da PR #502. Use depois
# do test_helper e do review_accept_helper:
#
#   load test_helper
#   load review_accept_helper
#   load review_log_helper
#
# Caixa-preta: o teste só chama `bin/kp-review-phased` como processo (o stdout, o stderr e o código de saída vêm
# de arquivos do próprio teste, nunca de `run`, porque o `run` mistura o stderr no stdout e as tarefas decidem
# pela ÚLTIMA linha do stdout), lê o `--json-out`, o log (`--log-dir`) e o log do fake ACP. Nada de rede, de
# sleep nem de importar código do KP. Tudo vive em BATS_TEST_TMPDIR.

# --- cenário comum ------------------------------------------------------------------------------------------------

LG_PROV_P1='{"providers":[{"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true}]}'
LG_PROV_P1_P2='{"providers":[
  {"name":"p1","baseUrl":"http://127.0.0.1:8091/v1","model":"llama3","active":true},
  {"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}'
# p1 EXTERNO (host que não é local) e p2 local: sem --allow-external-tier, p1 é pulado pelo consentimento.
LG_PROV_EXT_P2='{"providers":[
  {"name":"p1","baseUrl":"https://api.exemplo.com/v1","model":"llama3","active":true},
  {"name":"p2","baseUrl":"http://127.0.0.1:8092/v1","model":"qwen3"}]}'
LG_CAND='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"}]}'
LG_CAND_VAL='{"stages":[
  {"id":"cand","scope":"per_file","skill":"code-review","answer":"claims","session":"new","prompt":"Stage CANDIDATES for {file}"},
  {"id":"val","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc}"}]}'
# shellcheck disable=SC2034  # usado pelos .bats que carregam este helper
LG_USAGE_LIMIT='rate limit error: The usage limit has been reached'

# Variáveis de ambiente do tier-0 e da licença que o host pode ter e o teste nunca pode herdar.
lg_t0_clear() {
  unset KP_SAGE_REMORA_DIR KP_SAGE_LICENSE_JWT_FILE KP_SAGE_BIN KP_SAGE_PERSONA KP_SAGE_TIMEOUT \
    SAGE_LICENSE_JWT_FILE SAGE_LICENSE_STUDIO_BIN KP_LICENSE_CHECK_BIN KP_LICENSE_ED25519_PUB \
    KP_LICENSE_MLDSA_PUB KP_LICENSE_TEST_PUBKEY_OVERRIDE KP_REVIEW_CLJ_REQUIRED KP_REVIEW_CLJ_STUB_VERDICT
}

# lg_logdir <dir>: o diretório de log do chamador (criado aqui) e os argumentos `--log-dir` dos lg_pr*.
# LG_DIAG_NOLOG=1 (diagnóstico de quem escreve ou implementa a tarefa): roda os cenários SEM `--log-dir`, para
# conferir que a preparação e os controles do teste valem independentemente da opção nova.
lg_logdir() {
  L="$1"
  mkdir -p "$L"
  LG_LOGARGS=(--log-dir "$L")
  [ -z "${LG_DIAG_NOLOG:-}" ] || LG_LOGARGS=()
}

# lg_env <p1|p1p2|ext_p2> [matriz]: o cenário comum (modo PR, ACP, 3 arquivos, sem alegações). O log vai em $L
# (criado aqui); LG_LOGARGS leva `--log-dir "$L"` (o teste esvazia o array para rodar sem a opção).
lg_env() {
  ra_env_pr acp
  lg_t0_clear
  lg_logdir "${BATS_TEST_TMPDIR}/log"
  LG_N=0
  case "$1" in
    p1) ra_providers "$LG_PROV_P1"; export KP_REVIEW_LADDER_PROFILES=p1 ;;
    p1p2) ra_providers "$LG_PROV_P1_P2"; export KP_REVIEW_LADDER_PROFILES=p1,p2 ;;
    ext_p2) ra_providers "$LG_PROV_EXT_P2"; export KP_REVIEW_LADDER_PROFILES=p1,p2 ;;
  esac
  ra_matrix "${2:-$LG_CAND}"
  export FAKE_ACP_CLAIMS='NO_CLAIMS'
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py\nmodified\tc.py"
  export KP_REVIEW_PHASED_PROBE=1 KP_REVIEW_PHASED_BREAKER_N=3
  export RA_SHAPE_LOOSE=1
}

# TMPDIR do teste, vazio: o KP apaga o que cria; o log só fica no caminho declarado.
lg_tmpdir() {
  export TMPDIR="${BATS_TEST_TMPDIR}/tmpd"
  mkdir -p "$TMPDIR"
}

# Ambiente do tier-0 (a licença e o Remora de teste). lg_t0 <unlicensed|absent|skipped|escalated|resolved>.
# O `ra_env_common` exporta KP_REVIEW_SKIP_CLJ=1; aqui sai, exceto em `skipped`. A licença do stub só vale com
# o `kp-license-check-stub` (aceita só o conteúdo `valid-test-license`).
lg_license() {
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/test-valid-tier0.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy-ed25519-tier0.pub"
  : >"$KP_LICENSE_ED25519_PUB"
}
lg_remora() {
  export KP_SAGE_REMORA_DIR="${BATS_TEST_TMPDIR}/fake-remora"
  mkdir -p "$KP_SAGE_REMORA_DIR"
}
lg_t0() {
  lg_t0_clear
  export XDG_CONFIG_HOME="${HOME}/.config"
  mkdir -p "${XDG_CONFIG_HOME}/databoar"
  case "$1" in
    unlicensed) unset KP_REVIEW_SKIP_CLJ ;;
    absent) unset KP_REVIEW_SKIP_CLJ; lg_license; export KP_SAGE_BIN=kp-no-such-sage ;;
    skipped) export KP_REVIEW_SKIP_CLJ=1 ;;
    escalated) unset KP_REVIEW_SKIP_CLJ; lg_license; lg_remora; export KP_REVIEW_CLJ_STUB_VERDICT=escalate ;;
    resolved) unset KP_REVIEW_SKIP_CLJ; lg_license; lg_remora; export KP_REVIEW_CLJ_STUB_VERDICT=monitor ;;
  esac
}

# lg_clean_t0 <estado> <log-dir> <relatório>: o cenário dos A5.28-11/12/13 (e do A5.27-3).
lg_clean_t0() {
  lg_env p1 "$LG_CAND_VAL"
  lg_t0 "$1"
  lg_logdir "$2"
  export RA_REPORT="$3"
  rm -f "$RA_REPORT"
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb.py"
  export FAKE_ACP_CLAIMS='CLAIM|a.py:1|MEDIUM|problema plantado'
  export FAKE_ACP_VERDICT='VERDICT|CONFIRMED|a.py:1|confirmado'
}

# Grounding completo (sem --diff-only): o checkout é o do próprio KP (KP_REVIEW_ROOT), como no
# `kp_review_phased_stage1_fail.bats`. O `gitleaks` de teste (só neste PATH) deixa a cobertura completa,
# senão o tier-0 recusa um `monitor` (o CI não instala o gitleaks).
lg_full() {
  export KP_REVIEW_ROOT="$KP_ROOT"
  export KP_GH_STUB_PR_FILE="README.md"
  unset KP_GH_STUB_FILES
  local gl="${BATS_TEST_TMPDIR}/gitleaks-bin"
  mkdir -p "$gl"
  cat >"${gl}/gitleaks" <<'EOF'
#!/bin/sh
report=""
prev=""
for arg in "$@"; do
  if [ "$prev" = "--report-path" ]; then
    report=$arg
  fi
  prev=$arg
done
if [ -n "$report" ]; then
  printf '%s\n' '[]' >"$report"
fi
exit 0
EOF
  chmod +x "${gl}/gitleaks"
  export PATH="${gl}:${PATH}"
}

# --- execução -----------------------------------------------------------------------------------------------------

# lg_exec <args...>: roda o kp-review-phased; $LG_OUT (stdout), $LG_ERR (stderr) e $LG_RC (saída). Nunca falha.
lg_exec() {
  LG_N=$((LG_N + 1))
  LG_OUT="${BATS_TEST_TMPDIR}/lg-out.${LG_N}"
  LG_ERR="${BATS_TEST_TMPDIR}/lg-err.${LG_N}"
  LG_RC=0
  # shellcheck disable=SC2034  # LG_RC é lido pelos .bats
  LC_ALL=C timeout 120 "$KP_BIN/kp-review-phased" "$@" >"$LG_OUT" 2>"$LG_ERR" 3>&- || LG_RC=$?
}

# Modo PR com --diff-only e o log do chamador; os extras vêm por último.
lg_pr() {
  lg_exec --pr 1 --repo DataBoar/keen-platypus --diff-only --json-out "$RA_REPORT" "${LG_LOGARGS[@]}" "$@"
}

# Modo PR com grounding completo (sem --diff-only).
lg_pr_full() {
  lg_exec --pr 1 --repo DataBoar/keen-platypus --json-out "$RA_REPORT" "${LG_LOGARGS[@]}" "$@"
}

# --- leitura ------------------------------------------------------------------------------------------------------

# A última linha do stdout é exatamente $1.
lg_last_is() {
  local got
  got="$(tail -n 1 "$LG_OUT")"
  [ "$got" = "$1" ] || { printf 'última linha do stdout: [%s]\nesperada:               [%s]\n' "$got" "$1" >&2; return 1; }
}

# O stdout (ou o stderr) tem uma linha inteira que casa com a ERE: lg_has_line <out|err> <ERE>.
lg_has_line() {
  local f="$LG_OUT"
  [ "$1" = "err" ] && f="$LG_ERR"
  LC_ALL=C grep -Eq -- "$2" "$f"
}
lg_count_line() {
  local f="$LG_OUT"
  [ "$1" = "err" ] && f="$LG_ERR"
  LC_ALL=C grep -Ec -- "$2" "$f" || true
}

# O único *.jsonl de $L (falha se não houver exatamente um).
lg_log() {
  local f=("$L"/*.jsonl)
  { [ "${#f[@]}" -eq 1 ] && [ -f "${f[0]}" ]; } || { echo "esperava exatamente 1 log *.jsonl em $L, achei: ${f[*]}" >&2; return 1; }
  printf '%s' "${f[0]}"
}

# lg_py '<código python que usa `rows` (as linhas do log, objetos JSON)>' [args...]: leitura ESTRITA (UTF-8).
lg_py() {
  local f
  f="$(lg_log)" || return 1
  python3 -I -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    rows = [json.loads(l) for l in fh.read().split("\n") if l.strip()]
'"$1" "$f" "${@:2}"
}

# Todo log passa no validador Go (`kp-phased-report-validate --log`, desenho 5.28, contrato 2).
lg_validate() {
  local f bin="${BATS_FILE_TMPDIR}/kp-phased-report-validate"
  f="${1:-$(lg_log)}" || return 1
  "$bin" --log "$f" >"${BATS_TEST_TMPDIR}/lg-validate.out" 2>&1 || {
    echo "validador recusou o log: $(cat "${BATS_TEST_TMPDIR}/lg-validate.out")" >&2
    return 1
  }
}

# Quantos prompts chegaram ao fake (sonda e perguntas).
lg_prompts() {
  python3 -I -c '
import json, os
rows = [json.loads(l) for l in open(os.environ["FAKE_ACP_LOG"], encoding="utf-8") if l.strip()]
print(sum(1 for r in rows if r["call"] == "prompt"))'
}
