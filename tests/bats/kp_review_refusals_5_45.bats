#!/usr/bin/env bats
# Tarefa 5.45 (#533), A5.45-9 (escrita pelo dev, por ordem do operador, no lote de correção da PR #537): as
# recusas de hoje (usage_error, ref_mismatch, stage1_failed) continuam com a saída diferente de 0 e sem
# relatório com a pool ligada (KP_REVIEW_PHASED_PARALLEL=4), e nenhum filho do harness fica vivo depois que o KP
# sai. Mesmo cenário dos A5.28-1, 2 e 5 (review_log_helper.bash), com P = 4.

load test_helper
load review_accept_helper
load review_log_helper

setup_file() { ra_setup_file; }

# no process started by this run is still alive: every pid the run log saw (tool and model calls)
a5459_no_child_alive() {
  lg_py '
import os
pids = {r.get("pid") for r in rows if isinstance(r.get("pid"), int)}
pids.discard(None)
alive = []
for p in pids:
    try:
        st = open("/proc/%d/stat" % p).read()
    except OSError:
        continue
    if st.rsplit(")", 1)[1].split()[0] not in ("Z", "X"):
        alive.append(p)
# the start row carries the pid of the KP itself, which has exited
assert not alive, alive
models = [r for r in rows if r.get("ev") == "call" and r.get("kind") == "model"]
assert not models, models
'
}

@test "A5.45-9: usage_error with P = 4: exit 2, no report, no model call, no child alive" {
  lg_env p1
  export KP_REVIEW_PHASED_PARALLEL=4
  lg_exec --bogus --log-dir "$L" --json-out "$RA_REPORT"
  [ "$LG_RC" -eq 2 ]
  [ ! -e "$RA_REPORT" ]
  lg_last_is 'kp-review-phased: refused reason=usage_error arg=unknown'
  a5459_no_child_alive
}

@test "A5.45-9: ref_mismatch with P = 4: exit 2, no report, no model call, no child alive" {
  lg_env p1
  export KP_REVIEW_PHASED_PARALLEL=4
  lg_full
  export KP_GH_STUB_HEAD_REF="ffffffffffffffffffffffffffffffffffffffff"
  lg_pr_full
  [ "$LG_RC" -eq 2 ]
  [ ! -e "$RA_REPORT" ]
  lg_last_is 'kp-review-phased: refused reason=ref_mismatch'
  a5459_no_child_alive
}

@test "A5.45-9: stage1_failed with P = 4: exit 1, no report, no model call, no child alive" {
  lg_env p1
  export KP_REVIEW_PHASED_PARALLEL=4
  lg_full
  local stub="${BATS_TEST_TMPDIR}/cr/kp-code-review"
  mkdir -p "${BATS_TEST_TMPDIR}/cr"
  printf '#!/bin/sh\necho "stage1 falhou de proposito" >&2\nexit 1\n' >"$stub"
  chmod +x "$stub"
  export KP_CODE_REVIEW_BIN="$stub"
  lg_pr_full
  [ "$LG_RC" -eq 1 ]
  [ ! -e "$RA_REPORT" ]
  lg_last_is 'kp-review-phased: refused reason=stage1_failed'
  a5459_no_child_alive
}
