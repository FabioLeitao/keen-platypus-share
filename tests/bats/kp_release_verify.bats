#!/usr/bin/env bats

load test_helper

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-release-verify" && go build -o "${BATS_FILE_TMPDIR}/kp-release-verify" .)
}

setup() {
  RELEASE_VERIFY="${BATS_FILE_TMPDIR}/kp-release-verify"
  FIXTURE="$(cd "${BATS_TEST_DIRNAME}/../../testdata/release-verify/minimal" && pwd)"
}

@test "kp-release-verify: shared fixture exits 0" {
  run "$RELEASE_VERIFY" --install-dir "$FIXTURE" --provenance "$FIXTURE/provenance/local-provenance.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "kp-release-verify: missing subject exits 1" {
  local tmp
  tmp="${BATS_TEST_TMPDIR}/release-verify"
  mkdir -p "$tmp"
  cp -a "$FIXTURE/." "$tmp/"
  rm -f "$tmp/bin/sample-subject"
  run "$RELEASE_VERIFY" --install-dir "$tmp" --provenance "$tmp/provenance/local-provenance.json"
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing subject"* ]]
}
