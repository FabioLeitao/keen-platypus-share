#!/usr/bin/env bats
# Regressão do leak de kp-phased-prompt no gate da suíte (run-kp-tests.sh, keen-platypus#463): um KP morto por
# TERM (o `timeout` do A5.28-9) não passa pelo finally e deixava o prompt no diretório temporário da execução.
# O gate exporta TEMP, TMP e TMPDIR com o mesmo diretório, e o FPC lê TEMP antes de TMP e de TMPDIR; por isso o
# TMPDIR que um teste põe sozinho não basta para isolar o prompt. A regra do KP: o que ele cria, ele apaga, também
# quando é terminado por sinal, porque o prompt pode levar trecho de código.
#
# Caixa-preta, como o resto da 5.28: só `bin/kp-review-phased` como processo, com o fake ACP e o `gh` stub do
# review_log_helper. Nada de sleep no teste: o único tempo é o FAKE_SLOW, sob `timeout`.

load test_helper
load review_accept_helper
load review_log_helper

setup_file() { ra_setup_file; }

# Revisão da #508 (bloqueante 1): um processo que herda SIGHUP ignorado (nohup, job em segundo plano) não pode
# morrer com o HUP. O HUP vai ao binário nativo direto, e não ao despachante Python: o `kill` atinge só o PID
# do `exec`, e o despachante ignora o HUP sem repassá-lo, então o teste não exercitaria o tratador. A sincronia é
# o primeiro prompt no fake ACP (o processo já passou da inicialização); o `wait` pega o rc final.
@test "regression: KP com SIGHUP herdado como SIG_IGN sobrevive ao kill -HUP" {
  lg_env p1
  export LC_ALL=C
  # long enough for the HUP to find the process alive; the default 30 s was only waiting (the kill fails if it ended)
  export FAKE_ACP_SLOW_S=5
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb_FAKE_SLOW.py"
  ( trap '' HUP; exec "$KP_ROOT/fpc/kp-review-phased/kp_review_phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
      --json-out "$RA_REPORT" "${LG_LOGARGS[@]}" ) >"${BATS_TEST_TMPDIR}/hup-out" 2>"${BATS_TEST_TMPDIR}/hup-err" 3>&- &
  local pid=$! i=0
  until [ "$(lg_prompts)" -ge 1 ] || [ "$i" -ge 100 ]; do
    i=$((i + 1))
    sleep 0.1
  done
  [ "$(lg_prompts)" -ge 1 ]
  kill -HUP "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -ne 129 ] || { echo "morreu com o HUP (rc 129)" >&2; return 1; }
}

@test "regression: KP morto por TERM não deixa kp-phased-prompt no TEMP, no TMP nem no TMPDIR da execução" {
  lg_env p1
  local gate="${BATS_TEST_TMPDIR}/gate"
  mkdir -p "$gate"
  export TMPDIR="$gate" TMP="$gate" TEMP="$gate"
  export KP_GH_STUB_FILES="modified\ta.py\nmodified\tb_FAKE_SLOW.py\nmodified\tc.py"
  local rc=0
  LC_ALL=C timeout -k 2 10 "$KP_BIN/kp-review-phased" --pr 1 --repo DataBoar/keen-platypus --diff-only \
    --json-out "$RA_REPORT" --log-dir "$L" >"${BATS_TEST_TMPDIR}/tk-out" 2>"${BATS_TEST_TMPDIR}/tk-err" 3>&- || rc=$?
  [ "$rc" -eq 124 ]
  # controle: o processo chegou ao prompt do estágio lento, então o temporário existiu de fato
  lg_py '
models = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "model"]
ok = [m for m in models if m["result"] == "ok"]
assert [m["stage"] for m in ok][:2] == ["probe", "cand"], models
'
  local left
  left="$(find "$gate" -mindepth 1 -print)"
  [ -z "$left" ] || { echo "ficou no diretório temporário da execução: $left" >&2; return 1; }
}
