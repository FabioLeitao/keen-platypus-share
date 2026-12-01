#!/usr/bin/env bats
# Source size gate (ADR-0023, design 5.29, contract 6): D5.29-9 to D5.29-14.
# Each test builds its own git repository under BATS_TEST_TMPDIR and never touches the real one.

load test_helper

setup_repo() {
  GATE="$KP_ROOT/scripts/check-unit-size.sh"
  REPO="${BATS_TEST_TMPDIR}/kp-unit-size-${BATS_TEST_NUMBER}"
  mkdir -p "$REPO/scripts"
  git -C "$REPO" init -q
  git -C "$REPO" config user.email "kp-unit-size@test.invalid"
  git -C "$REPO" config user.name "kp-unit-size"
}

# lines_file <path> <n>: write a file of exactly n lines (wc -l == n) and track it.
lines_file() {
  local path="$1" n="$2"
  mkdir -p "$(dirname "$REPO/$path")"
  seq 1 "$n" >"$REPO/$path"
  git -C "$REPO" add -- "$path"
}

# exceptions <line>...: write the exception list, one argument per line.
exceptions() {
  printf '# path\tceiling\tissue\treason\n' >"$REPO/scripts/unit-size-exceptions.tsv"
  local line
  for line in "$@"; do
    printf '%s\n' "$line" >>"$REPO/scripts/unit-size-exceptions.tsv"
  done
}

@test "D5.29-9: a file of 1200 lines passes, one of 1201 fails with the limit message" {
  setup_repo
  lines_file fpc/common/kpok.pas 1200
  exceptions
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  lines_file fpc/common/kpbig.pas 1201
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"unit-size: fpc/common/kpbig.pas has 1201 lines (limit 1200); put new code in a new unit (ADR-0023)"* ]]
  [[ "$stderr" != *"kpok.pas"* ]]
}

@test "D5.29-10: an excepted file fails above its ceiling, passes at it, and asks to lower it below" {
  setup_repo
  exceptions "$(printf 'go/big.go\t1500\t#505\tlegacy')"

  lines_file go/big.go 1501
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"go/big.go"*"1501"* ]]

  lines_file go/big.go 1500
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]

  lines_file go/big.go 1499
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"unit-size: go/big.go shrank to 1499; lower its ceiling to 1499"* ]]
}

@test "D5.29-11: an exception for a file at or under the limit, or a deleted file, is stale" {
  setup_repo
  lines_file fpc/common/kpsmall.pas 1100
  exceptions "$(printf 'fpc/common/kpsmall.pas\t1500\t#505\tlegacy')" \
    "$(printf 'fpc/common/kpgone.pas\t1500\t#505\tlegacy')"
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"unit-size: drop the stale exception for fpc/common/kpsmall.pas"* ]]
  [[ "$stderr" == *"unit-size: drop the stale exception for fpc/common/kpgone.pas"* ]]
}

@test "D5.29-12: every malformed exception line fails citing its line number" {
  setup_repo
  lines_file a.pas 1300
  lines_file b.pas 1300
  lines_file c.pas 1300
  lines_file d.pas 1300
  # Line 1 is the header comment; the cases below are lines 2 to 7.
  exceptions "$(printf 'a.pas\tabc\t#505\tnot an integer')" \
    "$(printf 'b.pas\t900\t#505\tnot above the limit')" \
    "$(printf 'c.pas\t1300\t505\tissue without the hash')" \
    "$(printf 'd.pas\t1300\t#505')" \
    "$(printf 'a.pas\t1300\t#505\tfirst entry')" \
    "$(printf 'a.pas\t1300\t#505\trepeated path')"
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  local n
  for n in 2 3 4 5 7; do
    [[ "$stderr" == *"unit-size-exceptions.tsv:$n:"* ]]
  done
  [[ "$stderr" != *"unit-size-exceptions.tsv:6:"* ]]
}

@test "D5.29-13: testdata, vendor, untracked and out-of-scope files do not count" {
  setup_repo
  exceptions
  lines_file go/kpx/testdata/huge.go 5000
  lines_file go/vendor/lib/huge.go 5000
  lines_file docs/huge.md 5000
  seq 1 5000 >"$REPO/untracked.pas"
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "D5.29-13: files under bin/ count whatever their extension" {
  setup_repo
  exceptions
  lines_file bin/kp-tool 1201
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"unit-size: bin/kp-tool has 1201 lines"* ]]
}

@test "D5.29-14: two files over the limit are both reported in one run; all good prints nothing" {
  setup_repo
  exceptions
  lines_file a.py 1300
  lines_file rust/b.rs 1250
  lines_file c.sh 10
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"unit-size: a.py has 1300 lines"* ]]
  [[ "$stderr" == *"unit-size: rust/b.rs has 1250 lines"* ]]

  git -C "$REPO" rm -q --cached a.py rust/b.rs
  kp_run_stdout "$GATE" "$REPO"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

