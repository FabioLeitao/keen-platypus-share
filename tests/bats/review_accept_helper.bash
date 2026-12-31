# Helper dos testes de ACEITAÇÃO (caixa-preta) do relatório do kp-review-phased: tarefas 5.4 (#464),
# 5.5 (#465) e 5.6 (#466), épica kp-review-report. Use depois do test_helper:
#
#   load test_helper
#   load review_accept_helper
#
# Caixa-preta: o teste só chama `bin/kp-review-phased` e `bin/kp-code-review-pr-comment` como processos
# e lê o `--json-out` e o stdout. O harness é o hermético `go/kp-acp/fakeagent` (ACP) ou o stub
# `zero-phased` (exec); `gh` é o stub (modo PR) ou não existe (modo --base). Nada de rede, nada de
# importar o código FPC/Go, nada de ler o banco: o "banco do proxy" dos casos A5.5-8..11 é criado e
# alimentado pelo próprio teste, que é o papel do proxy.
#
# Marca de pendente: a de `striker_accept_helper.bash` (`pendente <tarefa> <issue> <corpo>`, XPASS estrito;
# `verifica <corpo>` quando o dev implementa). KP_ACCEPT_RUN_PENDING=1 roda os pendentes como testes
# normais; KP_ACCEPT_VERBOSE=1 mostra o diagnóstico de cada pendente que falhou.
#
# Determinismo: nenhum sleep; cada teste monta o seu repositório/relatório (nada compartilhado entre
# @test); LC_ALL=C nas execuções, para o resultado não depender do locale do host.

load striker_accept_helper

# Compila, uma vez por arquivo .bats, o que o kp-review-phased chama como processo.
ra_setup_file() {
  local root entry base
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-acp" && go build -o "${BATS_FILE_TMPDIR}/kp-acp" . && go build -o "${BATS_FILE_TMPDIR}/fakeagent" ./fakeagent)
  (cd "$root/go/kp-diff-prep" && go build -o "${BATS_FILE_TMPDIR}/kp-diff-prep" .)
  (cd "$root/go/kp-base-receipt" && go build -o "${BATS_FILE_TMPDIR}/kp-base-receipt" .)
  (cd "$root/go/kp-receipt-validate" && go build -o "${BATS_FILE_TMPDIR}/kp-receipt-validate" .)
  # the validator too, here, with the real HOME: built later under the test HOME (ra_env_common), a
  # GOTOOLCHAIN that differs from the local go downloads a read-only toolchain into the test dir,
  # which the TMPDIR detector then reports as a leak (keen-platypus#463)
  (cd "$root/go/kpreview" && go build -o "${BATS_FILE_TMPDIR}/kp-phased-report-validate" ./cmd/kp-phased-report-validate)
  # Stubs hermeticos sem o gh: o modo --base nao resolve o gh.
  mkdir -p "${BATS_FILE_TMPDIR}/stubs-no-gh"
  for entry in "${root}/tests/fixtures/bin-stubs"/*; do
    base="$(basename "$entry")"
    [[ "$base" == "gh" ]] && continue
    ln -sf "$entry" "${BATS_FILE_TMPDIR}/stubs-no-gh/${base}"
  done
}

# --- ambiente ----------------------------------------------------------------------------------

ra_env_common() {
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  export HOME="${BATS_TEST_TMPDIR}/ra-home"
  mkdir -p "$HOME"
  # 5.45: hermetic suites keep P=1 until A5.45-* exercises the pool (S22 on --pr is 4).
  export KP_REVIEW_PHASED_PARALLEL=1
  export KP_REVIEW_SKIP_CLJ=1
  export KP_HARNESS_CMD="zero-phased"
  export KP_CODE_REVIEW_GITLEAKS_BIN="${KP_ROOT}/scripts/.cache/gitleaks"
  export RA_REPORT="${BATS_TEST_TMPDIR}/report.json"
  rm -f "$RA_REPORT"
  unset KP_HARNESS_TRANSPORT KP_REVIEW_LADDER_PROFILES KP_REVIEW_LADDER_ALLOW_EXTERNAL KP_REVIEW_MATRIX \
    KP_REVIEW_PHASED_MAX_FILES KP_REVIEW_PHASED_MAX_CLAIMS KP_REVIEW_PHASED_MAX_FILE_BYTES \
    KP_HARNESS_SESSION_EVENTS KP_PROXY_REQUESTS_DB KP_PROXY_BASE_URL KP_PROXY_CLIENT_UA \
    FAKE_ACP_CLAIMS FAKE_ACP_VERDICT FAKE_ACP_ANSWER FAKE_ACP_FAIL_PROVIDER FAKE_ACP_FAIL_MESSAGE FAKE_ACP_NO_USAGE \
    KP_REVIEW_PHASED_DEADLINE_S KP_REVIEW_PHASED_BUDGET_PCT KP_REVIEW_PHASED_CHRONIC_N KP_GH_STUB_FILES \
    FAKE_ACP_VERDICT_REQUIRES FAKE_ACP_SESSION_EVENTS_DIR FAKE_ACP_RESOLVED_MODELS FAKE_ACP_ON_PROMPT_CMD \
    KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_REFUTE KP_ZERO_STUB_SECOND KP_ZERO_STUB_FAIL_PROVIDER \
    KP_ZERO_STUB_PROVIDERS KP_GH_STUB_DIFF_FAIL KP_GH_STUB_FILES KP_GH_STUB_DIFF_PAYLOAD_FILE \
    KP_REVIEW_CLJ_STUB_VERDICT ZERO_PROVIDER ZERO_RESPONSE_HEADER_TIMEOUT ZERO_STREAM_IDLE_TIMEOUT
}

ra_env_acp() {
  export KP_ACP_BIN="${BATS_FILE_TMPDIR}/kp-acp"
  export KP_HARNESS_ACP_CMD="${BATS_FILE_TMPDIR}/fakeagent"
  export FAKE_ACP_LOG="${BATS_TEST_TMPDIR}/fake-acp.jsonl"
  : >"$FAKE_ACP_LOG"
}

ra_env_exec() {
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-phased.jsonl"
  : >"$KP_ZERO_STUB_LOG"
}

# Modo PR (gh stub, --diff-only): ra_env_pr acp|exec
ra_env_pr() {
  ra_env_common
  export KP_GH_STUB_LOG="${BATS_TEST_TMPDIR}/gh.log"
  : >"$KP_GH_STUB_LOG"
  export KP_GH_STUB_PR_FILE="README.md"
  "ra_env_$1"
}

# Modo --base (repositório git local, com checkout): ra_env_base acp|exec. Cria $RA_REPO com a
# base (a.txt e AGENTS.md); quem chama escreve os arquivos e chama ra_commit.
ra_env_base() {
  ra_env_common
  export KP_DIFF_PREP_BIN="${BATS_FILE_TMPDIR}/kp-diff-prep"
  export KP_BASE_RECEIPT_BIN="${BATS_FILE_TMPDIR}/kp-base-receipt"
  export KP_RECEIPT_VALIDATE="${BATS_FILE_TMPDIR}/kp-receipt-validate"
  "ra_env_$1"
  RA_REPO="${BATS_TEST_TMPDIR}/ra-repo"
  rm -rf "$RA_REPO"
  mkdir -p "$RA_REPO"
  git -C "$RA_REPO" init -q
  git -C "$RA_REPO" config user.email "qa@exemplo.com"
  git -C "$RA_REPO" config user.name "qa"
  git -C "$RA_REPO" remote add origin "https://github.com/DataBoar/example.git"
  cp "$KP_ROOT/AGENTS.md" "$RA_REPO/AGENTS.md"
  # desde a 5.5 o --base le a tabela de familias do KP instalado, nunca do checkout revisado; a copia aqui so
  # mantem o checkout igual ao de antes (um checkout sem a tabela nao muda a revisao)
  mkdir -p "$RA_REPO/templates/kp-review-phased"
  cp "$KP_ROOT/templates/kp-review-phased/model-families.json" "$RA_REPO/templates/kp-review-phased/model-families.json"
  printf 'a\n' >"$RA_REPO/a.txt"
  git -C "$RA_REPO" add AGENTS.md a.txt templates
  git -C "$RA_REPO" commit -q -m base
  export KP_REVIEW_ROOT="$RA_REPO"
}

ra_commit() { # ra_commit <mensagem>: commita tudo o que o teste escreveu em $RA_REPO
  git -C "$RA_REPO" add -A
  git -C "$RA_REPO" commit -q -m "${1:-head}"
}

# --- execução ----------------------------------------------------------------------------------

# Modo PR: ra_review_pr [args...]; escreve $RA_REPORT.
ra_review_pr() {
  LC_ALL=C run timeout 120 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --json-out "$RA_REPORT" "$@"
}

# Modo --base: ra_review_base [args...]; o PATH não tem o gh.
ra_review_base() {
  local p
  p="${BATS_FILE_TMPDIR}/stubs-no-gh:${KP_BIN}:$(printf '%s' "$PATH" | tr ':' '\n' | grep -Fv "${KP_STUB_PATH}" | paste -sd: -)"
  PATH="$p" LC_ALL=C run timeout 120 "$KP_BIN/kp-review-phased" --base HEAD~1 --repo DataBoar/example \
    --json-out "$RA_REPORT" "$@"
}

# Validador Go do relatório (go/kpreview/cmd/kp-phased-report-validate, desenho 5.4, "Ponto de entrada do
# validador"): compilado sob demanda, para os testes que não o usam não dependerem de ele existir.
# ra_validate <relatório>: sai 0 e imprime "ok" se válido.
ra_validate() {
  local bin="${BATS_FILE_TMPDIR}/kp-phased-report-validate" out
  if [ ! -x "$bin" ]; then
    (cd "$KP_ROOT/go/kpreview" && go build -o "$bin" ./cmd/kp-phased-report-validate) || { echo "não compilou kp-phased-report-validate" >&2; return 1; }
  fi
  out="$("$bin" "$1")" || { echo "validador recusou o relatório: $out" >&2; return 1; }
  [ "$out" = "ok" ] || { echo "saída inesperada do validador: $out" >&2; return 1; }
}

# --- leitura do relatório ----------------------------------------------------------------------

# ra_json <arquivo> '<código python que usa `doc`>' [args...]: leitura ESTRITA (UTF-8 válido, sem tolerância).
# python3 -I: nada do ambiente do host entra no interpretador.
ra_json() {
  python3 -I -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:  # errors="strict": byte inválido derruba
    doc = json.load(fh)
'"$2" "$1" "${@:3}"
}

# Uma linha do log do fake (FAKE_ACP_LOG): ra_flog <call> <n> <campo> ("count" = quantas; "-" = ausente).
ra_flog() {
  python3 -I -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
rows = [r for r in rows if r["call"] == sys.argv[2]]
n, key = int(sys.argv[3]), sys.argv[4]
if key == "count":
    print(len(rows)); sys.exit(0)
print(rows[n].get(key, "-") if n < len(rows) else "-")
' "$FAKE_ACP_LOG" "$1" "$2" "${3:-count}"
}

# Matriz derivada da versionada (so os estagios pedidos, na ordem da matriz): ra_matrix <base|pr> <ids...>.
# Derivar (e nao escrever o prompt a mao) mantem o {evidence_note} que a 5.6 preenche.
ra_matrix_from() {
  local src="$KP_ROOT/templates/kp-review-phased/$1.json"
  shift
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix.json"
  python3 -I -c '
import json, sys
m = json.load(open(sys.argv[1], encoding="utf-8"))
keep = set(sys.argv[3:])
m["stages"] = [s for s in m["stages"] if s["id"] in keep]
assert {s["id"] for s in m["stages"]} == keep, "estagio ausente na matriz versionada"
json.dump(m, open(sys.argv[2], "w", encoding="utf-8"))
' "$src" "$KP_REVIEW_MATRIX" "$@"
}

# Matriz escrita à mão (estágios com os textos `Stage ...` que o fake reconhece): ra_matrix '<json>'.
ra_matrix() {
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix.json"
  printf '%s' "$1" >"$KP_REVIEW_MATRIX"
}

# O `providers list` do stub zero-phased: ra_providers '<json>'.
ra_providers() { export KP_ZERO_STUB_PROVIDERS="$1"; }

# Forma de um relatório v1 (nome e tipo dos campos que o cliente do relatório já lê): subconjunto,
# nunca igualdade (campos novos podem existir). ra_shape_check <relatório>
# RA_SHAPE_LOOSE=1: aceita relatório sem alegação e sem calls[] (rodada em que nenhuma pergunta foi respondida).
ra_shape_check() {
  ra_json "$1" '
import os
loose = os.environ.get("RA_SHAPE_LOOSE") == "1"
for k, t in {"schema_version": str, "pass_id": str, "repo": str, "status": str, "counters": dict, "tiers_used": list,
             "claims": list, "isolated_files": list, "calls": list}.items():
    if loose and k == "calls" and k not in doc:
        continue
    assert isinstance(doc[k], t), (k, type(doc[k]))
for k in ("files_reviewed", "claims", "confirmed", "refuted", "unverified", "skipped_by_cap"):
    assert type(doc["counters"][k]) is int and doc["counters"][k] >= 0, (k, doc["counters"].get(k))
keys = {"id", "severity", "file", "line", "in_diff", "verdict", "claim", "evidence", "refutation", "tier", "profile"}
assert loose or doc["claims"], "o cenário tem de ter alegação"
for c in doc["claims"]:
    assert keys <= set(c), sorted(keys - set(c))
    assert isinstance(c["in_diff"], bool) and all(isinstance(c[k], str) for k in keys - {"in_diff"}), c
assert doc["counters"]["claims"] == len(doc["claims"])
assert loose or doc["calls"], "sem calls[]"
for c in doc.get("calls", []):
    assert isinstance(c["label"], str) and type(c["secs"]) is int and isinstance(c["skill_loaded"], bool), c
'
}
