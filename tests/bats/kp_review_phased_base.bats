#!/usr/bin/env bats
# kp-review-phased --base: local git diff, kp-diff-prep, no gh (#233).

load test_helper

setup_file() {
  local root entry base
  root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  (cd "$root/go/kp-diff-prep" && go build -o "${BATS_FILE_TMPDIR}/kp-diff-prep" .)
  (cd "$root/go/kp-base-receipt" && go build -o "${BATS_FILE_TMPDIR}/kp-base-receipt" .)
  (cd "$root/go/kp-receipt-validate" && go build -o "${BATS_FILE_TMPDIR}/kp-receipt-validate" .)
  # Hermetic stubs for Stage 1 except gh (base mode must not resolve gh).
  export KP_BASE_STUB_PATH="${BATS_FILE_TMPDIR}/base-stubs-no-gh"
  mkdir -p "$KP_BASE_STUB_PATH"
  for entry in "${root}/tests/fixtures/bin-stubs"/*; do
    base="$(basename "$entry")"
    [[ "$base" == "gh" ]] && continue
    ln -sf "$entry" "${KP_BASE_STUB_PATH}/${base}"
  done
}

zlog() {
  python3 -c '
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
n, key = int(sys.argv[2]), sys.argv[3]
if n >= len(rows):
    print("-"); sys.exit(0)
row = rows[n]
val = row.get(key, row["opts"].get(key, "-")) if key != "count" else len(rows)
print(val)
' "$KP_ZERO_STUB_LOG" "$1" "$2"
}

zcount() {
  python3 -c 'import sys; print(sum(1 for l in open(sys.argv[1]) if l.strip()))' "$KP_ZERO_STUB_LOG"
}

base_env() {
  local _gv
  for _gv in $(compgen -e | grep '^GIT_'); do unset "$_gv"; done
  export HOME="${BATS_TEST_TMPDIR}/kp-base-home-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_REVIEW_SKIP_CLJ=1
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-phased-base-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_GH_STUB_LOG KP_REVIEW_LADDER_PROFILES
  unset KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_REFUTE KP_ZERO_STUB_FAIL_PROVIDER \
    KP_ZERO_STUB_CLAIMS_EXCEPT KP_ZERO_STUB_CLAIMS_BY_PROVIDER
  export KP_DIFF_PREP_BIN="${BATS_FILE_TMPDIR}/kp-diff-prep"
  local root="${BATS_TEST_TMPDIR}/kp-base-repo-${BATS_TEST_NUMBER}"
  rm -rf "$root"
  mkdir -p "$root"
  git -C "$root" init -q
  git -C "$root" config user.email "t@test.local"
  git -C "$root" config user.name "t"
  printf 'a\n' >"$root/a.txt"
  git -C "$root" add a.txt
  git -C "$root" commit -q -m a
  printf 'b\n' >"$root/b.txt"
  git -C "$root" add b.txt
  git -C "$root" commit -q -m b
  git -C "$root" remote add origin "https://github.com/DataBoar/example.git"
  local kp_root
  kp_root="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  cp "$kp_root/AGENTS.md" "$root/AGENTS.md"
  export KP_REVIEW_ROOT="$root"
  export KP_BASE_RECEIPT_BIN="${BATS_FILE_TMPDIR}/kp-base-receipt"
  export KP_RECEIPT_VALIDATE="${BATS_FILE_TMPDIR}/kp-receipt-validate"
}

# PATH with bin-stubs except gh — keeps semgrep etc. hermetic without exposing gh.
base_path() {
  printf '%s' "${KP_BASE_STUB_PATH}:${KP_BIN}:$(
    printf '%s' "$PATH" | tr ':' '\n' | grep -Fv "${KP_STUB_PATH}" | paste -sd: -
  )"
}

base_run() {
  # Distro gitleaks has no `git` subcommand. The trusted scan fail-closes
  # on that binary. The pinned 8.30.1 cache build is the one that can run
  # `gitleaks git` outside the worktree.
  export KP_CODE_REVIEW_GITLEAKS_BIN="${KP_ROOT}/scripts/.cache/gitleaks"
  PATH="$(base_path)" kp_run "$KP_BIN/kp-review-phased" "$@"
}

repo_sha() {
  git -C "$KP_REVIEW_ROOT" rev-parse "$1"
}

@test "base_run PATH: gh is not resolvable from stub fixtures" {
  local p gh_loc
  p="$(base_path)"
  gh_loc="$(PATH="$p" command -v gh 2>/dev/null || true)"
  if [[ -n "$gh_loc" ]]; then
    [[ "$gh_loc" != "${KP_STUB_PATH}/gh" ]]
    [[ ! -e "${KP_BASE_STUB_PATH}/gh" ]]
  fi
}

@test "base_run PATH: semgrep resolves inside base stub dir" {
  local p sm
  p="$(base_path)"
  sm="$(PATH="$p" command -v semgrep)"
  [[ "$sm" == "${KP_BASE_STUB_PATH}/semgrep" ]]
}

@test "kp-review-phased --base missing --pr missing is usage exit 2" {
  base_env
  base_run --repo DataBoar/example
  [ "$status" -eq 2 ]
  [[ "$output" == *"--pr obrigatório"* ]]
}

@test "kp-review-phased --base and --pr together is usage exit 2" {
  base_env
  base_run --base HEAD~1 --pr 1 --repo DataBoar/example
  [ "$status" -eq 2 ]
  [[ "$output" == *"--base e --pr são excludentes"* ]]
}

@test "kp-review-phased --base runs stage 1 without gh" {
  base_env
  base_run --base HEAD~1 --repo DataBoar/example
  [[ "$output" != *"config da base indisponivel"* ]]
  [[ "$output" != *"comando git ausente"* ]]
  [ "$status" -eq 0 ]
  [[ "$output" == *"base_sha:"* ]]
  [[ "$output" == *"head_sha:"* ]]
  [[ "$output" == *"Estágio 1"* ]]
  [[ "$output" == *"grounding:"* ]]
  [[ "$output" == *"$(repo_sha HEAD~1)"* ]]
  [[ "$output" == *"$(repo_sha HEAD)"* ]]
  [[ "$output" == *"pre-PR base review ladder"* ]]
  [[ "$output" == *"### Confirmed"* ]]
}

@test "kp-review-phased --base: leaked GIT_* is cleared before temp repo git" {
  export GIT_DIR="${BATS_TEST_TMPDIR}/poison-git-${BATS_TEST_NUMBER}"
  export GIT_INDEX_FILE="${BATS_TEST_TMPDIR}/poison-index-${BATS_TEST_NUMBER}"
  base_env
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"$(repo_sha HEAD)"* ]]
}

@test "kp-review-phased --base: dirty worktree and untracked files still emit coherent SHAs" {
  base_env
  printf 'dirty-b\n' >"$KP_REVIEW_ROOT/b.txt"
  printf 'untracked\n' >"$KP_REVIEW_ROOT/extra.tmp"
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"base_sha:"* ]]
  [[ "$output" == *"head_sha:"* ]]
  [[ "$output" == *"$(repo_sha HEAD~1)"* ]]
  [[ "$output" == *"$(repo_sha HEAD)"* ]]
  [[ "$output" == *"b.txt"* ]]
  [[ "$output" != *"extra.tmp"* ]]
}

@test "kp-review-phased --base: dirty worktree against origin/main" {
  base_env
  git -C "$KP_REVIEW_ROOT" branch -M main
  local origin_main
  origin_main="$(repo_sha HEAD~1)"
  git -C "$KP_REVIEW_ROOT" update-ref "refs/remotes/origin/main" "$origin_main"
  printf 'wip\n' >>"$KP_REVIEW_ROOT/b.txt"
  base_run --base origin/main --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"$origin_main"* ]]
  [[ "$output" == *"$(repo_sha HEAD)"* ]]
  [[ "$output" == *"- **base_sha:**"* ]]
  [[ "$output" == *"- **head_sha:**"* ]]
}

@test "kp-review-phased --base: renamed file in commit range" {
  base_env
  git -C "$KP_REVIEW_ROOT" mv b.txt renamed.txt
  git -C "$KP_REVIEW_ROOT" commit -q -m rename
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"renamed.txt"* ]]
}

@test "kp-review-phased --base: removed file skips deterministic scanner" {
  base_env
  printf 'c\n' >"$KP_REVIEW_ROOT/c.txt"
  git -C "$KP_REVIEW_ROOT" add c.txt
  git -C "$KP_REVIEW_ROOT" commit -q -m add-c
  git -C "$KP_REVIEW_ROOT" rm c.txt
  git -C "$KP_REVIEW_ROOT" commit -q -m rm-c
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"c.txt removido no diff, pulando scanner"* ]]
}

@test "kp-review-phased --base: detached HEAD at tip" {
  base_env
  local tip
  tip="$(repo_sha HEAD)"
  git -C "$KP_REVIEW_ROOT" checkout -q "$tip"
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"$tip"* ]]
}

@test "kp-review-phased --base: unknown base ref fails closed" {
  base_env
  base_run --base no-such-ref-233 --repo DataBoar/example
  [ "$status" -eq 2 ]
  [[ "$output" == *"grounding: base_ref_invalid"* ]]
}

@test "regression #290: --base does not leave kp-diff-prep artifacts in TMPDIR" {
  local tmp_watch rcpt leftover
  base_env
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  tmp_watch="${BATS_TEST_TMPDIR}/kp-tmpdir-watch-${BATS_TEST_NUMBER}"
  rcpt="${BATS_TEST_TMPDIR}/kp-base-receipt-tmp-${BATS_TEST_NUMBER}.json"
  rm -rf "$tmp_watch"
  mkdir -p "$tmp_watch"
  # FPC GetTempDir reads TEMP, then TMP, then TMPDIR; run-kp-tests.sh sets all three (#463).
  TMPDIR="$tmp_watch" TMP="$tmp_watch" TEMP="$tmp_watch"
  export TMPDIR TMP TEMP
  base_run --base HEAD~1 --repo DataBoar/example --receipt "$rcpt"
  [ "$status" -eq 0 ]
  [ -f "$rcpt" ]
  leftover="$(find "$tmp_watch" -mindepth 1 -maxdepth 1 -name 'kp-diff-prep*' 2>/dev/null | head -n 1 || true)"
  [ -z "$leftover" ]
}

@test "kp-review-phased --base --receipt writes kp-receipt-validate clean JSON" {
  base_env
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  local rcpt="${BATS_TEST_TMPDIR}/kp-base-receipt-${BATS_TEST_NUMBER}.json"
  base_run --base HEAD~1 --repo DataBoar/example --receipt "$rcpt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"receipt JSON:"* ]]
  [ -f "$rcpt" ]
  run "$KP_RECEIPT_VALIDATE" "$rcpt"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"valid":true'* ]]
  [[ "$output" == *'"verdict":"clean"'* ]]
  run grep -q '"schema_version": "1.2"' "$rcpt"
  [ "$status" -eq 0 ]
  run grep -q "$(repo_sha HEAD~1)" "$rcpt"
  [ "$status" -eq 0 ]
  run grep -q "$(repo_sha HEAD)" "$rcpt"
  [ "$status" -eq 0 ]
}

@test "kp-review-phased --base --receipt: head change to .kp/code-security surfaces kp/kp-config-changed" {
  base_env
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
  mkdir -p "$KP_REVIEW_ROOT/.kp/code-security"
  printf '{"schema_version":"1","suppressions":[]}\n' >"$KP_REVIEW_ROOT/.kp/code-security/suppressions.json"
  git -C "$KP_REVIEW_ROOT" add .kp/code-security/suppressions.json
  git -C "$KP_REVIEW_ROOT" commit -q -m "add suppressions on head"
  local rcpt="${BATS_TEST_TMPDIR}/kp-base-receipt-trust-${BATS_TEST_NUMBER}.json"
  base_run --base HEAD~1 --repo DataBoar/example --receipt "$rcpt"
  [ "$status" -eq 0 ]
  run grep -q 'kp/kp-config-changed' "$rcpt"
  [ "$status" -eq 0 ]
  run "$KP_RECEIPT_VALIDATE" "$rcpt"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"valid":true'* ]]
}

@test "kp-review-phased --base: root path with a same-basename sibling is reviewed, not ambiguous" {
  local root="${BATS_TEST_TMPDIR}/kp-base-ambig-${BATS_TEST_NUMBER}"
  rm -rf "$root"
  mkdir -p "$root/a" "$root/b"
  git -C "$root" init -q
  git -C "$root" config user.email "t@test.local"
  git -C "$root" config user.name "t"
  printf 'x\n' >"$root/a/foo.txt"
  printf 'y\n' >"$root/b/foo.txt"
  git -C "$root" add -A
  git -C "$root" commit -q -m init
  git -C "$root" remote add origin "https://github.com/DataBoar/example.git"
  git -C "$root" mv a/foo.txt foo.txt
  git -C "$root" commit -q -m mv
  export KP_REVIEW_ROOT="$root"
  export HOME="${BATS_TEST_TMPDIR}/kp-base-home-ambig-${BATS_TEST_NUMBER}"
  mkdir -p "$HOME"
  export KP_REVIEW_SKIP_CLJ=1
  export KP_HARNESS_CMD="zero-phased"
  export KP_HARNESS_TRANSPORT="exec"
  export KP_ZERO_STUB_LOG="${BATS_TEST_TMPDIR}/zero-phased-base-ambig-${BATS_TEST_NUMBER}.jsonl"
  : >"$KP_ZERO_STUB_LOG"
  unset KP_GH_STUB_LOG KP_REVIEW_LADDER_PROFILES
  unset KP_ZERO_STUB_CLAIMS KP_ZERO_STUB_VERDICT KP_ZERO_STUB_REFUTE KP_ZERO_STUB_FAIL_PROVIDER \
    KP_ZERO_STUB_CLAIMS_EXCEPT KP_ZERO_STUB_CLAIMS_BY_PROVIDER
  export KP_DIFF_PREP_BIN="${BATS_FILE_TMPDIR}/kp-diff-prep"
  export KP_BASE_RECEIPT_BIN="${BATS_FILE_TMPDIR}/kp-base-receipt"
  export KP_RECEIPT_VALIDATE="${BATS_FILE_TMPDIR}/kp-receipt-validate"
  cp "$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)/AGENTS.md" "$root/AGENTS.md"
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "${output}${stderr}" != *"ambiguous_path"* ]]
  [[ "${output}${stderr}" == *"foo.txt"* ]]
}

@test "kp-review-phased --base: candidates validate refute through harness" {
  base_env
  export KP_ZERO_STUB_CLAIMS='CLAIM|b.txt:1|HIGH|high claim\nCLAIM|b.txt:2|MEDIUM|medium claim'
  export KP_ZERO_STUB_VERDICT='VERDICT|CONFIRMED|b.txt:1|stub evidence high'
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"pre-PR base review ladder"* ]]
  [[ "$output" == *"b.txt:1"* ]]
  [ "$(zcount)" -ge 3 ]
  [ "$(zlog 0 stage)" = "candidates" ]
}

@test "kp-review-phased --base: MEDIUM claim does not reach refute stage" {
  base_env
  export KP_ZERO_STUB_CLAIMS='CLAIM|b.txt:2|MEDIUM|only medium'
  export KP_ZERO_STUB_VERDICT='VERDICT|CONFIRMED|b.txt:2|medium ok'
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  local n i
  n="$(zcount)"
  for i in $(seq 0 $(( n - 1 ))); do
    [[ "$(zlog "$i" stage)" != "refute" ]]
  done
}

# 5.36 contract 9: with stage 1 recorded in --base, a complete stage 1 and an LLM without verdicts is
# partial with exit 0, as in --pr (it was failed and exit 1).
@test "kp-review-phased --base: all harness tiers fail yields status partial and exit 0" {
  base_env
  export KP_REVIEW_LADDER_PROFILES="local-a"
  export KP_ZERO_STUB_FAIL_PROVIDER="local-a"
  export KP_ZERO_STUB_CLAIMS='CLAIM|b.txt:1|MEDIUM|needs validate'
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"- **status:** partial"* ]]
  [[ "$output" == *"sem veredito"* ]] || [[ "$output" == *"external_not_authorized"* ]] || [[ "$output" == *"failed"* ]]
}

@test "kp-review-phased --base: external tier skipped without consent" {
  base_env
  export KP_REVIEW_LADDER_PROFILES="ext-c"
  export KP_ZERO_STUB_CLAIMS='CLAIM|b.txt:1|MEDIUM|x'
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 1 ]
  [[ "$output" == *"egress externo não autorizado"* ]]
  [ "$(zcount)" -eq 0 ]
}

@test "kp-review-phased --base: per-row profile pinning honoured" {
  base_env
  export KP_REVIEW_MATRIX="${BATS_TEST_TMPDIR}/matrix-base-${BATS_TEST_NUMBER}.json"
  python3 -c '
import json, sys
m = {"schema":1,"subject":"base","stages":[
  {"id":"candidates","scope":"per_file","skill":"code-review","answer":"claims","session":"new",
   "profile":"local-b","prompt":"Stage CANDIDATES for {file}"},
  {"id":"validate","scope":"per_claim","skill":"code-review","answer":"verdict","session":"new","prompt":"Stage VALIDATE {claim_loc}"}]}
json.dump(m, open(sys.argv[1],"w"))
' "$KP_REVIEW_MATRIX"
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [ "$(zlog 0 provider)" = "local-b" ]
}

@test "kp-review-phased --base: one valid file and one off-contract file is partial (#286)" {
  base_env
  printf 'b2\n' >>"$KP_REVIEW_ROOT/b.txt"
  printf 'c\n' >"$KP_REVIEW_ROOT/c.txt"
  git -C "$KP_REVIEW_ROOT" add b.txt c.txt
  git -C "$KP_REVIEW_ROOT" commit -q -m both
  export KP_ZERO_STUB_CLAIMS='CLAIM|b.txt:2|MEDIUM|real claim on b'
  export KP_ZERO_STUB_CLAIMS_EXCEPT='c.txt=THOUGHT: yes, the answer is correct.'
  export KP_ZERO_STUB_VERDICT='VERDICT|CONFIRMED|b.txt:2|kept'
  base_run --base HEAD~1 --repo DataBoar/example
  [ "$status" -eq 0 ]
  [[ "$output" == *"- **status:** partial"* ]]
  [[ "$output" == *"format_errors:** 1"* ]]
  [[ "$output" == *"real claim on b"* ]]
  [[ "$output" != *"THOUGHT:"* ]]
}

# 5.28 (#504), D5.28-12: the tier-0 absent or without a license is a normal case in the receipt of --base.
base_t0_env() {
  base_env
  unset KP_REVIEW_SKIP_CLJ KP_SAGE_REMORA_DIR KP_SAGE_LICENSE_JWT_FILE SAGE_LICENSE_JWT_FILE KP_SAGE_BIN \
    KP_LICENSE_CHECK_BIN KP_LICENSE_ED25519_PUB KP_REVIEW_CLJ_REQUIRED KP_REVIEW_CLJ_STUB_VERDICT
  export XDG_CONFIG_HOME="${HOME}/.config"
  mkdir -p "$XDG_CONFIG_HOME"
  export KP_ZERO_STUB_CLAIMS="NO_CLAIMS"
}

base_t0_coverage() {
  python3 -I -c '
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
print([t["coverage"] for t in d["tools"] if t["name"] == "kp-review-clj-tier0"][0])' "$1"
}

@test "D5.28-12: --base --receipt sem licença: kp-review-clj-tier0 not_authorized, recibo válido, saída 0" {
  base_t0_env
  local rcpt="${BATS_TEST_TMPDIR}/rcpt-unlicensed.json"
  base_run --base HEAD~1 --repo DataBoar/example --receipt "$rcpt"
  [ "$status" -eq 0 ]
  [ "$(base_t0_coverage "$rcpt")" = "not_authorized" ]
  run "$KP_RECEIPT_VALIDATE" "$rcpt"
  [[ "$output" == *'"valid":true'* ]]
  [[ "$output" == *'"verdict":"incomplete"'* ]]
}

@test "D5.28-12: --base --receipt com licença do stub e sem Remora: kp-review-clj-tier0 not_installed, saída 0" {
  base_t0_env
  export KP_SAGE_LICENSE_JWT_FILE="${BATS_TEST_TMPDIR}/t0.lic"
  printf 'valid-test-license' >"$KP_SAGE_LICENSE_JWT_FILE"
  export KP_LICENSE_CHECK_BIN="${KP_BASE_STUB_PATH}/kp-license-check-stub"
  export KP_LICENSE_ED25519_PUB="${BATS_TEST_TMPDIR}/dummy.pub"
  : >"$KP_LICENSE_ED25519_PUB"
  export KP_SAGE_BIN=kp-no-such-sage
  local rcpt="${BATS_TEST_TMPDIR}/rcpt-absent.json"
  base_run --base HEAD~1 --repo DataBoar/example --receipt "$rcpt"
  [ "$status" -eq 0 ]
  [ "$(base_t0_coverage "$rcpt")" = "not_installed" ]
  run "$KP_RECEIPT_VALIDATE" "$rcpt"
  [[ "$output" == *'"valid":true'* ]]
}
