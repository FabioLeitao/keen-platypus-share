#!/usr/bin/env bats

load test_helper

setup_file() {
  local root
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-inventory" && go build -o "${BATS_FILE_TMPDIR}/kp-inventory" ./cmd/kp-inventory)
}

setup() {
  INVENTORY="${BATS_FILE_TMPDIR}/kp-inventory"
  FIXTURE_GO="$(cd "${BATS_TEST_DIRNAME}/../../go/kp-inventory/testdata/repos/go" && pwd)"
  GOLDEN_GO="${BATS_TEST_DIRNAME}/../../go/kp-inventory/testdata/golden/go.inventory.json"
  GOLDEN_GO="$(cd "$(dirname "$GOLDEN_GO")" && pwd)/$(basename "$GOLDEN_GO")"
}

@test "kp-inventory: go fixture matches golden JSON" {
  run bash -c 'env KP_INVENTORY_HERMETIC_HOST=1 "$1" "$2" | cmp -s - "$3"' bash "$INVENTORY" "$FIXTURE_GO" "$GOLDEN_GO"
  [ "$status" -eq 0 ]
}

@test "kp-inventory: no args exits 2" {
  run "$INVENTORY"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage:"* ]]
}

@test "kp-inventory: --help exits 0" {
  run "$INVENTORY" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"usage:"* ]]
}

@test "kp-inventory: python shim dispatches when native is built" {
  local root native
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  native="${root}/go/kp-inventory/kp-inventory"
  if [[ ! -x "$native" ]]; then
    (cd "$root/go/kp-inventory" && go build -o kp-inventory ./cmd/kp-inventory)
  fi
  run env KP_NATIVE_BIN="$native" python3 "$root/bin/kp-inventory" "$FIXTURE_GO"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"schema_version":"1"'* ]]
}
