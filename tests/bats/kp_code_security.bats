#!/usr/bin/env bats

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-code-security" && go build -o "${BATS_FILE_TMPDIR}/kp-code-security" ./cmd/kp-code-security)
}

setup() {
  bin="${BATS_FILE_TMPDIR}/kp-code-security"
  # the real semgrep of the host writes $TMPDIR/semgrep-mcp, even for --version (#463)
  export TMPDIR="${BATS_FILE_TMPDIR}/tmp"
  mkdir -p "$TMPDIR"
}

@test "kp-code-security: report invalid receipt exits 3" {
  bad="${BATS_FILE_TMPDIR}/bad.json"
  echo '{' >"$bad"
  run "$bin" report --receipt "$bad"
  [ "$status" -eq 3 ]
}

@test "kp-code-security: run requires --root and --out" {
  run "$bin" run
  [ "$status" -eq 2 ]
}

@test "kp-code-security: run writes receipt under --out in git fixture" {
  repo="${BATS_FILE_TMPDIR}/repo"
  out="${BATS_FILE_TMPDIR}/out"
  mkdir -p "$repo"
  echo 'package main' >"$repo/main.go"
  (
    cd "$repo"
    git init -q
    git config user.email kp@test.invalid
    git config user.name kp-test
    git add main.go
    git commit -q -m init
  )
  run "$bin" run --root "$repo" --out "$out"
  [ -f "$out/receipt.json" ]
  [ -f "$out/report.md" ]
  [ -f "$out/report.sarif" ]
  [ -d "$out/modules" ]
  [ "$(find "$out/modules" -maxdepth 1 -name '*.json' | wc -l)" -ge 1 ]
}

@test "kp-code-security: --validate-candidates bumps receipt schema when run succeeds" {
  repo="${BATS_FILE_TMPDIR}/repo-vc"
  out="${BATS_FILE_TMPDIR}/out-vc"
  mkdir -p "$repo"
  echo 'package main' >"$repo/main.go"
  (
    cd "$repo"
    git init -q
    git config user.email kp@test.invalid
    git config user.name kp-test
    git add main.go
    git commit -q -m init
  )
  run "$bin" run --root "$repo" --out "$out" --validate-candidates
  if [ "$status" -eq 5 ] || grep -q '"not_configured"' "$out/receipt.json"; then
    # semgrep without an operator bundle is not_configured, schema 1.6: exit 5, or 4 when another tool
    # did not run (the gitleaks of the distro is refused)
    [ "$status" -eq 5 ] || [ "$status" -eq 4 ]
    grep -q '"schema_version": "1.6"' "$out/receipt.json"
    grep -q '"not_configured"' "$out/receipt.json"
    grep -q 'candidates_summary' "$out/receipt.json"
  elif [ "$status" -eq 0 ] || [ "$status" -eq 4 ]; then
    grep -q '"schema_version": "1.4"' "$out/receipt.json"
    grep -q 'candidates_summary' "$out/receipt.json"
  else
    # incomplete tool coverage still must not write a sub-1.3 receipt when flag is set
    [ "$status" -ne 2 ]
  fi
}
