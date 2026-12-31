#!/usr/bin/env bats

load test_helper

setup() {
  kp_bats_common_setup
  export KP_VALIDATE_SAVED_HARNESS_CMD="${KP_HARNESS_CMD:-}"
  unset KP_HARNESS_CMD
}

teardown() {
  if [[ -n "${KP_VALIDATE_SAVED_HARNESS_CMD:-}" ]]; then
    export KP_HARNESS_CMD="$KP_VALIDATE_SAVED_HARNESS_CMD"
  else
    unset KP_HARNESS_CMD
  fi
}

@test "kp-validate missing target is usage failure" {
  export HOME="${BATS_TEST_TMPDIR}/kp-validate-home"
  mkdir -p "$HOME"
  kp_run "$KP_BIN/kp-validate"
  [ "$status" -eq 1 ]
  [[ "$output" == *"uso: kp-validate"* ]]
}

@test "kp-validate --model without name is usage exit 2" {
  export HOME="${BATS_TEST_TMPDIR}/kp-validate-home"
  mkdir -p "$HOME"
  kp_run "$KP_BIN/kp-validate" lab.example --model
  [ "$status" -eq 2 ]
  [[ "$output" == *"--model exige"* ]]
}

@test "kp-validate path mode runs stub recon then stub zero" {
  export HOME="${BATS_TEST_TMPDIR}/kp-validate-home"
  mkdir -p "$HOME"
  local stubdir="${BATS_TEST_TMPDIR}/kp-validate-stubs"
  local prompt_copy="${BATS_TEST_TMPDIR}/kp-validate-prompt-copy.txt"
  mkdir -p "$stubdir"
  cat >"$stubdir/kp-recon" <<'EOF'
#!/usr/bin/env bash
echo "22/tcp open ssh"
exit 0
EOF
  chmod +x "$stubdir/kp-recon"
  KP_TEST_ZERO_PROMPT_COPY="${prompt_copy}" \
    KP_RECON_BIN="${stubdir}/kp-recon" kp_run "$KP_BIN/kp-validate" lab.example --model stub-model
  [ "$status" -eq 0 ]
  [[ "$output" == *"Stage 1"* ]]
  [[ "$output" == *"Stage 4"* ]]
  grep -q 'lab.example' "$prompt_copy"
}

@test "kp-validate does not write through legacy fixed prompt path" {
  export HOME="${BATS_TEST_TMPDIR}/kp-validate-home-symlink"
  mkdir -p "$HOME"
  local tmp="${BATS_TEST_TMPDIR}/kp-validate-tmpdir"
  local victim="${BATS_TEST_TMPDIR}/kp-validate-victim.txt"
  local stubdir="${BATS_TEST_TMPDIR}/kp-validate-stubs-symlink"
  rm -rf "$tmp"
  mkdir -p "$tmp" "$stubdir"
  echo 'unchanged' >"$victim"
  ln -s "$victim" "$tmp/kp-validate-prompt.txt"
  cat >"$stubdir/kp-recon" <<'EOF'
#!/usr/bin/env bash
echo "22/tcp open ssh"
exit 0
EOF
  chmod +x "$stubdir/kp-recon"
  TMPDIR="$tmp" TMP="$tmp" TEMP="$tmp" KP_RECON_BIN="${stubdir}/kp-recon" kp_run "$KP_BIN/kp-validate" lab.example --model stub-model
  [ "$status" -eq 0 ]
  [[ "$(cat "$victim")" == 'unchanged' ]]
  local leftover=0
  local d
  for d in "$tmp"/kp-validate.*; do
    if [[ -e "$d" ]]; then
      leftover=1
      break
    fi
  done
  [ "$leftover" -eq 0 ]
}

@test "kp-validate prompt stays in a mode 0700 dir and never at the fixed path" {
  export HOME="${BATS_TEST_TMPDIR}/kp-validate-home-private"
  mkdir -p "$HOME"
  local stubdir="${BATS_TEST_TMPDIR}/kp-validate-private-stubs"
  local report="${BATS_TEST_TMPDIR}/kp-validate-prompt-report.txt"
  local tmp="${BATS_TEST_TMPDIR}/kp-validate-private-tmp"
  local bin="${KP_VALIDATE_BIN:-$KP_BIN/kp-validate}"
  rm -rf "$stubdir" "$tmp"
  rm -f "$report" /tmp/kp-validate-prompt.txt
  mkdir -p "$stubdir" "$tmp"
  cat >"$stubdir/kp-recon" <<'EOF'
#!/usr/bin/env bash
echo "22/tcp open ssh"
exit 0
EOF
  cat >"$stubdir/zero" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "--version" ]]; then
  echo "zero stub"
  exit 0
fi
path=""
i=1
while [[ \$i -le \$# ]]; do
  if [[ "\${!i}" == "-f" ]]; then
    j=\$((i + 1))
    path="\${!j}"
    break
  fi
  i=\$((i + 1))
done
parent=\$(dirname "\$path")
mode=\$(stat -c '%a' "\$parent")
uid=\$(stat -c '%u' "\$parent")
printf 'path=%s\nparent=%s\nmode=%s\nuid=%s\n' "\$path" "\$parent" "\$mode" "\$uid" > "$report"
exit 0
EOF
  chmod +x "$stubdir/kp-recon" "$stubdir/zero"
  PATH="$stubdir:$PATH" TMPDIR="$tmp" TMP="$tmp" TEMP="$tmp" KP_RECON_BIN="${stubdir}/kp-recon" \
    kp_run "$bin" lab.example --model stub-model
  [ "$status" -eq 0 ]
  [ ! -e /tmp/kp-validate-prompt.txt ]
  [ "$(sed -n 's/^mode=//p' "$report")" = "700" ]
  [ "$(sed -n 's/^uid=//p' "$report")" = "$(id -u)" ]
  local prompt_path parent
  prompt_path="$(sed -n 's/^path=//p' "$report")"
  parent="$(sed -n 's/^parent=//p' "$report")"
  [[ "$prompt_path" == "$tmp"/kp-validate.*/prompt.txt ]]
  [ ! -e "$parent" ]
  [ ! -e "$prompt_path" ]
}
