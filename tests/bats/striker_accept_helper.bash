# Helper dos testes de ACEITAÇÃO (caixa-preta) do kp-striker: tarefas 2.1 (#447), 2.2 (#448) e
# 2.3 (#456), épica kp-striker-fail-closed. Use depois do test_helper:
#
#   load test_helper
#   load striker_accept_helper
#
# Caixa-preta: o teste só compila o binário e o chama como processo (ambiente limpo com `env -i`),
# e observa saída, código de saída, stdout/stderr e o que foi ou não executado (sentinelas).
# Nada de importar o código Go, nada de rede, nada de instalador real.
#
# Mundo de cada teste (sa_world), tudo em BATS_TEST_TMPDIR:
#   SA_CWD      diretório corrente "hostil": go/kp-acp/kp-acp, bin/kp-{health,recon,vuln-scan,cve-lookup,otel}
#               e latent-lynx falsos; se rodarem, gravam $SA_SENT/hostil.<nome>. Também bin/kp-redact falso
#               e go/kp-redact/go.mod (marcador de raiz), mas NUNCA um kp-redact na raiz do cwd (ver
#               docs/desenho/2.1.md, "Casos da revisão 1").
#   SA_INSTALL  instalação válida (KP_REPO_ROOT): bin/kp-{health,recon,vuln-scan,cve-lookup} falsos que
#               gravam $SA_SENT/instalado.<nome> com os argumentos recebidos, um por linha.
#   SA_SENT     diretório dos sentinelas. Vazio = nada foi executado.
#   SA_OBS      observações do dublê do kp-acp (prompt-N.txt), separadas dos sentinelas.
#   SA_TMP      TMPDIR do striker. Vazio depois de uma recusa = nenhum efeito colateral.
#
# Pendente (princípio 2 da skill preparar-testes, "falha esperada estrita"): `pendente` roda o corpo;
# se ele falhar, o teste é pulado ("pendente: tarefa X"); se ele PASSAR, o teste FALHA (XPASS estrito),
# o que obriga o dev a trocar `pendente <ID> <issue> corpo` por `verifica corpo` no PR da tarefa.
#   KP_ACCEPT_RUN_PENDING=1  roda os pendentes como testes normais (vê a falha de verdade).
#   KP_ACCEPT_VERBOSE=1      imprime (fd 3) o diagnóstico de cada pendente que falhou.

# Compila o kp-striker uma vez por arquivo .bats (setup_file).
sa_setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-striker" && go build -o "${BATS_FILE_TMPDIR}/kp-striker-built" .)
}

# --- marca de pendente -------------------------------------------------------------------------

# verifica CORPO [ARGS...]: roda o corpo num subshell com `set -e`; falhou = teste falha.
verifica() {
  local out rc
  set +e
  out="$( (set -e; "$@") 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$out"
    return 1
  fi
}

# pendente ID ISSUE CORPO [ARGS...]
pendente() {
  local id="$1" issue="$2" out rc
  shift 2
  if [ -n "${KP_ACCEPT_RUN_PENDING:-}" ]; then
    verifica "$@"
    return
  fi
  set +e
  out="$( (set -e; "$@") 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -eq 0 ]; then
    printf 'XPASS(strict): o corpo passou, mas o teste ainda está marcado pendente (tarefa %s, %s).\n' "$id" "$issue"
    printf 'Troque `pendente %s %s` por `verifica` neste teste.\n' "$id" "$issue"
    return 1
  fi
  if [ -n "${KP_ACCEPT_VERBOSE:-}" ]; then
    printf '%s\n' "$out" >&3
  fi
  skip "pendente: tarefa ${id} (${issue}) ainda não implementada"
}

# --- mundo de cada teste -----------------------------------------------------------------------

# Resolve um comando fora dos stubs/bin do repo que o test_helper põe na frente do PATH.
sa_real_cmd() {
  local p
  while IFS= read -r p; do
    case "$p" in
      "${KP_STUB_PATH:-/nao-existe}"/* | "${KP_BIN:-/nao-existe}"/*) continue ;;
    esac
    printf '%s' "$p"
    return 0
  done < <(type -ap "$1")
  return 1
}

# sa_fake_script ARQUIVO CORPO: script executável.
sa_fake_script() {
  mkdir -p "$(dirname "$1")"
  printf '#!/bin/sh\n%s\n' "$2" >"$1"
  chmod 0755 "$1"
}

sa_world() {
  local base="$BATS_TEST_TMPDIR" t n
  SA_HOME="$base/home"
  SA_TMP="$base/tmp"
  SA_PATHDIR="$base/pathbin"
  SA_CWD="$base/cwd-hostil"
  SA_SENT="$base/sentinelas"
  SA_OBS="$base/observacoes"
  SA_INSTALL="$base/instalacao"
  SA_STRIKER="$base/striker/kp-striker"
  SA_OUTF="$base/stdout.txt"
  SA_ERRF="$base/stderr.txt"
  SA_RC=""
  SA_ACP=""
  SA_BYNAME=""
  mkdir -p "$SA_HOME" "$SA_TMP" "$SA_PATHDIR" "$SA_CWD" "$SA_SENT" "$SA_OBS" "$SA_INSTALL" "$base/striker"
  # PATH restrito: só o que os falsos e o dublê usam. Sem mitmdump, tshark nem kp-redact.
  for t in sh cat grep head cut expr printf touch; do
    ln -s "$(sa_real_cmd "$t")" "$SA_PATHDIR/$t"
  done
  # O binário é COPIADO: rodando de go/kp-striker/ o ResolveRedactBin acharia o bin/kp-redact do repo.
  cp "${BATS_FILE_TMPDIR}/kp-striker-built" "$SA_STRIKER"
  # Diretório corrente hostil.
  sa_fake_script "$SA_CWD/go/kp-acp/kp-acp" "touch '$SA_SENT/hostil.kp-acp'"
  for n in kp-health kp-recon kp-vuln-scan kp-cve-lookup kp-otel; do
    sa_fake_script "$SA_CWD/bin/$n" "touch '$SA_SENT/hostil.$n'"
  done
  sa_fake_script "$SA_CWD/latent-lynx" "touch '$SA_SENT/hostil.latent-lynx'"
  sa_fake_script "$SA_CWD/bin/kp-redact" "touch '$SA_SENT/hostil.kp-redact'
cat"
  mkdir -p "$SA_CWD/go/kp-redact"
  printf 'module hostil\n' >"$SA_CWD/go/kp-redact/go.mod"
  # Instalação válida.
  for n in kp-health kp-recon kp-vuln-scan kp-cve-lookup; do
    sa_fake_script "$SA_INSTALL/bin/$n" "printf '%s\\n' \"\$@\" >'$SA_SENT/instalado.$n'
printf 'saida-falsa-de-$n para o alvo 127.0.0.1\\n'"
  done
  # Ambiente do striker: só KP_RUN_NO_OTEL=1; o resto cada caso põe (sa_setenv) ou deixa ausente.
  unset SA_E
  declare -gA SA_E=([KP_RUN_NO_OTEL]=1)
}

sa_setenv() { SA_E["$1"]="$2"; }
sa_unsetenv() { unset 'SA_E[$1]'; }

# --- dublê do kp-acp ---------------------------------------------------------------------------

sa_json_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '%s' "$s"
}

# sa_frag TEXTO [skill]: fragmento JSON da resposta de um prompt (com tools não vazio se "skill").
sa_frag() {
  local f
  f="\"ok\":true,\"text\":\"$(sa_json_escape "$1")\""
  if [ "${2:-}" = "skill" ]; then
    f="$f,\"tools\":[{\"kind\":\"skill\",\"title\":\"security-recon\"}]"
  fi
  printf '%s' "$f"
}

# sa_acp_double FRAG...: cria o dublê em SA_ACP. hello/session/quit respondem ok; cada prompt, em
# ordem, devolve o próximo fragmento. Grava $SA_SENT/acp-iniciou ao iniciar e copia o text_file de
# cada prompt para $SA_OBS/prompt-N.txt (o striker apaga o arquivo depois do retorno).
sa_acp_double() {
  local d="$BATS_TEST_TMPDIR/acp" i=0 f
  mkdir -p "$d"
  for f in "$@"; do
    printf '%s' "$f" >"$d/resp-$i"
    i=$((i + 1))
  done
  printf '0' >"$d/state"
  SA_ACP="$d/kp-acp-double.sh"
  {
    printf "#!/bin/sh\nD='%s'\nO='%s'\ntouch '%s/acp-iniciou'\n" "$d" "$SA_OBS" "$SA_SENT"
    cat <<'CORPO'
while IFS= read -r line; do
  id=$(printf '%s' "$line" | grep -o '"id":[0-9]*' | head -1 | cut -d: -f2)
  case "$line" in
    *'"op":"hello"'*)
      printf '{"id":%s,"ok":true}\n' "$id"
      ;;
    *'"op":"session"'*)
      printf '{"id":%s,"ok":true,"session":"sessao-falsa"}\n' "$id"
      ;;
    *'"op":"quit"'*)
      printf '{"id":%s,"ok":true}\n' "$id"
      exit 0
      ;;
    *'"op":"prompt"'*)
      n=$(cat "$D/state")
      k=$(expr "$n" + 1)
      tf=$(printf '%s' "$line" | grep -o '"text_file":"[^"]*"' | cut -d'"' -f4)
      if [ -n "$tf" ]; then cat "$tf" >"$O/prompt-$k.txt"; fi
      if [ -f "$D/resp-$n" ]; then
        printf '{"id":%s,%s}\n' "$id" "$(cat "$D/resp-$n")"
      else
        printf '{"id":%s,"ok":false,"error":"duble sem resposta roteirizada para o prompt %s"}\n' "$id" "$k"
      fi
      printf '%s' "$k" >"$D/state"
      ;;
  esac
done
CORPO
  } >"$SA_ACP"
  chmod 0755 "$SA_ACP"
}

# sa_acp_flow [LINHA-DE-TOOL]: roteiro completo e válido. Com LINHA, o 1º prompt pede
# [TOOL: LINHA] (com tools não vazio, senão o portão de skill recusa antes); depois a fase 1 e a
# fase 2 terminam citando o alvo. Sem LINHA, o modelo não pede ferramenta.
sa_acp_flow() {
  local final1 final2
  final1="$(sa_frag "Modelo de ameaça para 127.0.0.1 com base só no que as ferramentas devolveram.")"
  final2="$(sa_frag "Plano de ataque para 127.0.0.1 (somente texto).")"
  if [ -n "${1:-}" ]; then
    sa_acp_double "$(sa_frag "[TOOL: $1]" skill)" "$final1" "$final2"
  else
    sa_acp_double "$final1" "$final2"
  fi
}

# --- execução e asserções ----------------------------------------------------------------------

# sa_exec ARGS...: roda o striker copiado, a partir do cwd hostil, só com o ambiente de SA_E.
# Com SA_BYNAME=1 o striker é chamado PELO NOME (`kp-striker`, argv0 sem barra), com o diretório
# absoluto da cópia no fim do PATH restrito, como o kp-stage4 o chama.
sa_exec() {
  local -a kv=()
  local k path="$SA_PATHDIR" cmd="$SA_STRIKER"
  if [ -n "${SA_BYNAME:-}" ]; then
    path="$SA_PATHDIR:$(dirname "$SA_STRIKER")"
    cmd="kp-striker"
  fi
  for k in "${!SA_E[@]}"; do
    kv+=("$k=${SA_E[$k]}")
  done
  SA_RC=0
  (cd "$SA_CWD" && timeout 30 env -i HOME="$SA_HOME" TMPDIR="$SA_TMP" PATH="$path" "${kv[@]}" "$cmd" "$@") >"$SA_OUTF" 2>"$SA_ERRF" || SA_RC=$?
}

sa_sentinels() { (cd "$SA_SENT" && ls -A | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'); }

sa_fail() {
  printf 'FALHA: %s\n--- saída (rc)=%s\n--- stdout:\n%s\n--- stderr:\n%s\n--- sentinelas: [%s]\n--- TMPDIR: [%s]\n' \
    "$*" "$SA_RC" "$(cat "$SA_OUTF" 2>/dev/null)" "$(cat "$SA_ERRF" 2>/dev/null)" "$(sa_sentinels)" "$(ls -A "$SA_TMP" | tr '\n' ' ')"
  exit 1
}

sa_expect_rc() { [ "$SA_RC" = "$1" ] || sa_fail "código de saída esperado $1"; }
sa_expect_err_has() { grep -qF -- "$1" "$SA_ERRF" || sa_fail "stderr deveria conter: $1"; }
sa_expect_out_has() { grep -qF -- "$1" "$SA_OUTF" || sa_fail "stdout deveria conter: $1"; }
sa_expect_out_empty() { [ ! -s "$SA_OUTF" ] || sa_fail "stdout deveria estar vazio"; }
sa_expect_tmpdir_empty() { [ -z "$(ls -A "$SA_TMP")" ] || sa_fail "TMPDIR deveria estar vazio (nenhum kp-striker-*)"; }

# sa_expect_sentinels NOME...: o conjunto EXATO de sentinelas (em ordem alfabética C); nenhum = "".
sa_expect_sentinels() {
  local want="$*"
  [ "$(sa_sentinels)" = "$want" ] || sa_fail "sentinelas esperados [$want]"
}

# sa_expect_sentinel_args NOME ARG...: o conteúdo do sentinela são exatamente os ARG, um por linha.
sa_expect_sentinel_args() {
  local name="$1"
  shift
  printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/esperado.txt"
  [ -f "$SA_SENT/$name" ] || sa_fail "sentinela $name não existe"
  cmp -s "$BATS_TEST_TMPDIR/esperado.txt" "$SA_SENT/$name" || sa_fail "argumentos de $name diferem do esperado ($*)"
}
