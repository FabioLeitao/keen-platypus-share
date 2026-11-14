#!/usr/bin/env bats

load test_helper

@test "kp-code-review -- -delete does not treat target as find -delete over cwd (#276)" {
  local work="${BATS_TEST_TMPDIR}/kp-cr-dash-target"
  rm -rf "$work"
  mkdir -p "$work/-delete"
  printf 'keep\n' >"$work/keep.txt"
  printf '#!/usr/bin/env bash\necho ok\n' >"$work/-delete/a.sh"
  chmod +x "$work/-delete/a.sh"
  printf 'print(1)\n' >"$work/-delete/b.py"

  pushd "$work" >/dev/null
  PATH="${KP_LINT_STUB_PATH}:${KP_STUB_PATH}:${KP_BIN}:${PATH}" \
    kp_run "$KP_BIN/kp-code-review" -- -delete
  popd >/dev/null
  [ "$status" -eq 0 ]
  [[ "$output" != *"informe exatamente um alvo"* ]]
  [[ "$output" == *"=== kp-code-review: -delete ==="* ]]
  [ -f "$work/keep.txt" ]
  [ -f "$work/-delete/a.sh" ]
}
