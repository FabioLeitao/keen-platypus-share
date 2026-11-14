#!/usr/bin/env bats

load test_helper

setup_file() {
  if command -v pandoc >/dev/null 2>&1; then
    export KP_PUBLISH_PANDOC_AVAILABLE=1
  else
    export KP_PUBLISH_PANDOC_AVAILABLE=0
  fi
}

@test "kp-publish rejects envelope missing kind with exit 3" {
  if [[ "${KP_PUBLISH_PANDOC_AVAILABLE:-0}" -eq 0 ]]; then
    skip "pandoc required for this test"
  fi
  local out_dir
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/missing-kind.json" \
    --out-dir "$out_dir" --name bad-kind --audience dev --format md
  [ "$status" -eq 3 ]
  [[ "$output" == *"envelope inválido"* ]]
  rm -rf "$out_dir"
}

@test "kp-publish rejects empty findings list with exit 3" {
  if [[ "${KP_PUBLISH_PANDOC_AVAILABLE:-0}" -eq 0 ]]; then
    skip "pandoc required for this test"
  fi
  local out_dir
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/missing-findings.json" \
    --out-dir "$out_dir" --name bad-findings --audience dev --format md
  [ "$status" -eq 3 ]
  [[ "$output" == *"findings"* ]]
  rm -rf "$out_dir"
}

@test "positive: kp-publish accepts valid envelope and writes dev markdown" {
  if [[ "${KP_PUBLISH_PANDOC_AVAILABLE:-0}" -eq 0 ]]; then
    skip "pandoc required for this test"
  fi
  local out_dir md_file
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-minimal.json" \
    --out-dir "$out_dir" --name hermetic-test --audience dev --format md
  [ "$status" -eq 0 ]
  md_file="$(find "$out_dir" -maxdepth 1 -name '*_hermetic-test_publ-dev.md' -print -quit)"
  [[ -n "$md_file" ]]
  [[ -f "$md_file" ]]
  grep -q "KP-TEST-RULE" "$md_file"
  grep -q "Hermetic suite positive-path finding" "$md_file"
  rm -rf "$out_dir"
}

@test "kp-publish --format jsonl writes one JSON line per finding without pandoc" {
  local out_dir jsonl_file line_count
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-multi.json" \
    --out-dir "$out_dir" --name jsonl-multi --format jsonl
  [ "$status" -eq 0 ]
  jsonl_file="$(find "$out_dir" -maxdepth 1 -name '*_jsonl-multi.jsonl' -print -quit)"
  [[ -n "$jsonl_file" ]]
  [[ -f "$jsonl_file" ]]
  line_count="$(wc -l <"$jsonl_file")"
  [ "$line_count" -eq 2 ]
  while IFS= read -r line; do
    [[ -n "$line" ]]
    echo "$line" | jq -e . >/dev/null
  done <"$jsonl_file"
  [[ "$output" == *"JSONL:"* ]]
  [[ "$output" == *"kp-publish: pronto (jsonl)"* ]]
  rm -rf "$out_dir"
}

@test "kp-publish jsonl lines contain expected flattened fields" {
  local out_dir jsonl_file
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-multi.json" \
    --out-dir "$out_dir" --name jsonl-fields --format jsonl
  [ "$status" -eq 0 ]
  jsonl_file="$(find "$out_dir" -maxdepth 1 -name '*_jsonl-fields.jsonl' -print -quit)"
  [[ -n "$jsonl_file" ]]

  local with_observed without_observed
  with_observed="$(jq -c 'select(.finding_id == "KP-TEST-001")' "$jsonl_file")"
  without_observed="$(jq -c 'select(.finding_id == "KP-TEST-002")' "$jsonl_file")"
  [[ -n "$with_observed" ]]
  [[ -n "$without_observed" ]]

  for field in finding_id rule_id level severity_label message target tool pipeline_stage bestial evidence observed_at exported_at; do
    echo "$with_observed" | jq -e "has(\"$field\")" >/dev/null
    echo "$without_observed" | jq -e "has(\"$field\")" >/dev/null
  done

  [[ "$(echo "$with_observed" | jq -r '.finding_id')" == "KP-TEST-001" ]]
  [[ "$(echo "$with_observed" | jq -r '.rule_id')" == "KP-TEST-RULE-A" ]]
  [[ "$(echo "$with_observed" | jq -r '.level')" == "error" ]]
  [[ "$(echo "$with_observed" | jq -r '.severity_label')" == "Alta" ]]
  [[ "$(echo "$with_observed" | jq -r '.target')" == "10.0.0.1:443" ]]
  [[ "$(echo "$with_observed" | jq -r '.tool')" == "kp-test-fixture" ]]
  [[ "$(echo "$with_observed" | jq -r '.pipeline_stage')" == "4" ]]
  [[ "$(echo "$with_observed" | jq -r '.bestial')" == "keen-platypus" ]]
  [[ "$(echo "$with_observed" | jq -r '.observed_at')" == "2026-01-15T10:30:00Z" ]]
  [[ "$(echo "$without_observed" | jq -r '.observed_at')" == "null" ]]

  echo "$with_observed" | jq -e '.exported_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?[+-][0-9]{2}:[0-9]{2}$")' >/dev/null
  echo "$without_observed" | jq -e '.exported_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?[+-][0-9]{2}:[0-9]{2}$")' >/dev/null

  rm -rf "$out_dir"
}

@test "kp-publish --format jsonl --audience dev exports all findings regardless of audience" {
  local out_dir jsonl_file line_count
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-multi.json" \
    --out-dir "$out_dir" --name jsonl-aud --audience dev --format jsonl
  [ "$status" -eq 0 ]
  jsonl_file="$(find "$out_dir" -maxdepth 1 -name '*_jsonl-aud.jsonl' -print -quit)"
  [[ -n "$jsonl_file" ]]
  line_count="$(wc -l <"$jsonl_file")"
  [ "$line_count" -eq 2 ]
  jq -e 'select(.finding_id == "KP-TEST-001")' "$jsonl_file" >/dev/null
  jq -e 'select(.finding_id == "KP-TEST-002")' "$jsonl_file" >/dev/null
  rm -rf "$out_dir"
}

@test "kp-publish rejects --comment-to with --format jsonl" {
  local out_dir
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-minimal.json" \
    --out-dir "$out_dir" --name jsonl-comment --format jsonl \
    --comment-to pr:DataBoar/keen-platypus#99 --dry-run
  [ "$status" -eq 2 ]
  [[ "$output" == *"--comment-to não combina com --format jsonl"* ]]
  rm -rf "$out_dir"
}

@test "kp-publish --format jsonl does not write audience markdown files" {
  local out_dir jsonl_file md_count
  out_dir="$(mktemp -d)"
  kp_run "$KP_BIN/kp-publish" \
    --findings "$KP_FIXTURE_ROOT/envelopes/valid-minimal.json" \
    --out-dir "$out_dir" --name jsonl-no-md --format jsonl
  [ "$status" -eq 0 ]
  jsonl_file="$(find "$out_dir" -maxdepth 1 -name '*_jsonl-no-md.jsonl' -print -quit)"
  [[ -n "$jsonl_file" ]]
  [[ -f "$jsonl_file" ]]
  md_count="$(find "$out_dir" -maxdepth 1 -name '*_publ-*.md' | wc -l)"
  [ "$md_count" -eq 0 ]
  rm -rf "$out_dir"
}
