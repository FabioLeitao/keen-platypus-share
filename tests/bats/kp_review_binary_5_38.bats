#!/usr/bin/env bats
# Tarefa 5.38 (#518): pelo processo, com o diff que o git gera de verdade. Um arquivo de texto com a
# frase `Binary files ` num comentário continua revisável (fora de skipped_files); um binário de verdade
# continua pulado como `binary`, mas NÃO deixa o outcome não conclusivo — só os limites geram
# files_skipped (o binário, como o lockfile, fica fora da cobertura incompleta).
# Os casos puros ficam em fpc/tests/testkpphasedbinary.pas.

load test_helper
load review_accept_helper

setup_file() { ra_setup_file; }

@test "D5.38: comentário com 'Binary files ' continua texto; binário de verdade não dá files_skipped" {
  ra_env_base acp
  export FAKE_ACP_CLAIMS="NO_CLAIMS"
  printf '// Binary files a/hostil.pas and b/hostil.pas differ\nbegin end.\n' >"$RA_REPO/hostil.pas"
  printf 'bin\000data\n' >"$RA_REPO/blob.bin"
  ra_commit "head"
  ra_review_base
  [ "$status" -eq 0 ]
  ra_json "$RA_REPORT" '
sf = {i["path"]: i["code"] for i in doc["skipped_files"]}
assert "hostil.pas" not in sf, "arquivo de texto com a frase saiu como pulado: %r" % sf
assert sf.get("blob.bin") == "binary", "binário de verdade não foi pulado como binary: %r" % sf
o = doc["outcome"]
assert o["conclusive"] is True, o
assert "files_skipped" not in o["reasons"], o
'
}
