#!/usr/bin/env bats

load test_helper

@test "kp-recon-export --help via python dispatcher" {
  kp_run "$KP_BIN/kp-recon-export" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"uso: kp-recon-export"* ]]
}

@test "kp-recon-export writes markdown with frontmatter into ZERO_RECON_OUT_DIR" {
  local out_dir="${BATS_TEST_TMPDIR}/recon-out"
  mkdir -p "$out_dir"
  export ZERO_RECON_OUT_DIR="$out_dir"
  local src="${BATS_TEST_TMPDIR}/recon-body.md"
  printf 'open ports: none\n' >"$src"
  kp_run "$KP_BIN/kp-recon-export" --target "lab host" --file "$src"
  [ "$status" -eq 0 ]
  local md
  md="$(find "$out_dir" -name '*_lab-host_recon.md' -print -quit)"
  [[ -n "$md" ]]
  grep -q 'Recon Report' "$md"
  grep -q 'open ports: none' "$md"
  [[ -f "${md%.md}.pdf" ]]
}

@test "kp-recon-export-audience --format md writes three variants and sha256" {
  local out_dir="${BATS_TEST_TMPDIR}/aud-out"
  mkdir -p "$out_dir"
  local src="${BATS_TEST_TMPDIR}/finding.md"
  cat >"$src" <<'EOF'
---
title: "Finding demo"
date: 2026-01-03
severity: alta
cve: CVE-2026-0000
---
body evidence here
EOF
  kp_run "$KP_BIN/kp-recon-export-audience" --target demo --file "$src" --out-dir "$out_dir" --format md
  [ "$status" -eq 0 ]
  [[ "$output" == *"origem SHA-256"* ]]
  [[ -f "$out_dir/2026-01-03_demo_dev.md" ]]
  [[ -f "$out_dir/2026-01-03_demo_pmo.md" ]]
  [[ -f "$out_dir/2026-01-03_demo_ciso.md" ]]
  grep -q 'body evidence here' "$out_dir/2026-01-03_demo_dev.md"
}
