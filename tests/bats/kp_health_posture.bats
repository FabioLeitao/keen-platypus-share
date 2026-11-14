#!/usr/bin/env bats

load test_helper

@test "kp-health --install-missing dry-run offers grype and not host audit tools" {
  local stub brew_log
  stub="$(mktemp -d)"
  brew_log="${stub}/brew.log"
  printf '%s\n' '#!/bin/sh' 'echo "$@" >> "'"${brew_log}"'"' 'exit 0' >"${stub}/brew"
  printf '%s\n' '#!/bin/sh' 'exit 0' >"${stub}/sudo"
  printf '%s\n' '#!/bin/sh' 'exit 0' >"${stub}/apt-get"
  printf '%s\n' '#!/bin/sh' 'echo zero' 'exit 0' >"${stub}/zero"
  printf '%s\n' '#!/bin/sh' 'echo NAME' 'exit 0' >"${stub}/ollama"
  chmod 755 "${stub}/brew" "${stub}/sudo" "${stub}/apt-get" "${stub}/zero" "${stub}/ollama"
  local old_path="${PATH}"
  PATH="${stub}:/usr/bin:/bin"
  unset KP_HOST_POSTURE KP_OSCAP_CONTENT KP_OSCAP_PROFILE
  kp_run "$KP_BIN/kp-health" --install-missing --dry-run --yes
  PATH="${old_path}"
  [[ "$output" == *"dry-run [grype-"* ]]
  [[ "$output" != *"dry-run [lynis-"* ]]
  [[ "$output" != *"dry-run [oscap-"* ]]
  [[ "$output" != *"dry-run [scap-"* ]]
  [[ "$output" == *"KP_HOST_POSTURE=1"* ]]
  [[ ! -f "$brew_log" ]]
  rm -rf "$stub"
}

@test "kp-health --install-missing dry-run offers lynis and oscap when posture is on" {
  local stub brew_log
  stub="$(mktemp -d)"
  brew_log="${stub}/brew.log"
  printf '%s\n' '#!/bin/sh' 'echo "$@" >> "'"${brew_log}"'"' 'exit 0' >"${stub}/brew"
  printf '%s\n' '#!/bin/sh' 'exit 0' >"${stub}/sudo"
  printf '%s\n' '#!/bin/sh' 'exit 0' >"${stub}/apt-get"
  printf '%s\n' '#!/bin/sh' 'echo zero' 'exit 0' >"${stub}/zero"
  printf '%s\n' '#!/bin/sh' 'echo NAME' 'exit 0' >"${stub}/ollama"
  chmod 755 "${stub}/brew" "${stub}/sudo" "${stub}/apt-get" "${stub}/zero" "${stub}/ollama"
  local old_path="${PATH}"
  PATH="${stub}:/usr/bin:/bin"
  export KP_HOST_POSTURE=1
  unset KP_OSCAP_CONTENT KP_OSCAP_PROFILE
  kp_run "$KP_BIN/kp-health" --install-missing --dry-run --yes
  PATH="${old_path}"
  unset KP_HOST_POSTURE
  [[ "$output" == *"dry-run [lynis-"* ]]
  [[ "$output" == *"dry-run [oscap-"* ]]
  [[ "$output" == *"dry-run [scap-"* ]]
  [[ ! -f "$brew_log" ]]
  rm -rf "$stub"
}

@test "kp-doctor fails a declared oscap profile when the binary and content are absent" {
  local stub
  stub="$(mktemp -d)"
  printf '%s\n' '#!/bin/sh' 'if [ "$1" = "exec" ]; then echo skill; exit 0; fi' 'echo "zero stub 0.1+hdrtimeout.acpusage"' 'exit 0' >"${stub}/zero"
  printf '%s\n' '#!/bin/sh' 'echo NAME' 'echo stub:latest' 'exit 0' >"${stub}/ollama"
  printf '%s\n' '#!/bin/sh' 'echo "pipelock version 0.0.0-test"' 'exit 0' >"${stub}/pipelock"
  chmod 755 "${stub}/zero" "${stub}/ollama" "${stub}/pipelock"
  local old_path="${PATH}"
  PATH="${stub}:/usr/bin:/bin"
  export KP_HOST_POSTURE=1
  export KP_OSCAP_PROFILE=cis
  export KP_OSCAP_CONTENT="${stub}/no-scap"
  kp_run "$KP_BIN/kp-doctor"
  local st="$status"
  PATH="${old_path}"
  unset KP_HOST_POSTURE KP_OSCAP_PROFILE KP_OSCAP_CONTENT
  [ "$st" -eq 1 ]
  [[ "$output" == *"oscap-declared"* ]]
  rm -rf "$stub"
}
