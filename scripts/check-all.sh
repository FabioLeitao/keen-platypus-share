#!/usr/bin/env bash
# check-all.sh — local mirror of .github/workflows/security.yml (issue #84).
#
# From repo root:
#   ./scripts/check-all.sh              # all gates (respects --skip-*)
#   ./scripts/check-all.sh --fast       # pre-push: shellcheck + unit size + bats + gitleaks + rewrites + semgrep
#   ./scripts/check-all.sh --skip-semgrep
#
set -Eeuo pipefail

# Minimum Go toolchain for the local gates. The host Go 1.27.2 stdlib has GO-2026-6859 (net/http, fixed in 1.27.4) and GO-2026-6809 (crypto/x509, fixed in 1.27.3), so govulncheck fails. GO-2026-7038 (encoding/json) is fixed in 1.27.5. '+auto' keeps a newer host Go and switches only when the host is older. A GOTOOLCHAIN set by the operator wins.
KP_GO_MIN_TOOLCHAIN="${KP_GO_MIN_TOOLCHAIN:-go1.27.5}"
export GOTOOLCHAIN="${GOTOOLCHAIN:-${KP_GO_MIN_TOOLCHAIN}+auto}"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# shellcheck source=scripts/lib/kp-tool-bootstrap.sh
source "$REPO_ROOT/scripts/lib/kp-tool-bootstrap.sh"
# shellcheck source=scripts/lib/kp-git-hooks.sh
source "$REPO_ROOT/scripts/lib/kp-git-hooks.sh"
# shellcheck source=scripts/lib/kp-gates.sh
source "$REPO_ROOT/scripts/lib/kp-gates.sh"
# shellcheck source=scripts/lib/kp-pre-push-stamp.sh
source "$REPO_ROOT/scripts/lib/kp-pre-push-stamp.sh"
# shellcheck source=scripts/lib/kp-tmp-hygiene.sh
source "$REPO_ROOT/scripts/lib/kp-tmp-hygiene.sh"

FAST=0
SKIP_SEMGREP=0
SKIP_ZIZMOR=0
SKIP_ACTIONLINT=0
SKIP_KP_TESTS=0
SKIP_GITLEAKS=0
SKIP_SHELLCHECK=0
SKIP_OSV=0
SKIP_CROSS_COMPILE=0
SKIP_GOSEC=0
SKIP_GOVULNCHECK=0
FAILED_GATES=()
STAMP_OK=1

usage() {
  cat <<'EOF'
Uso: ./scripts/check-all.sh [opções]

Espelha os jobs de .github/workflows/security.yml localmente.

Opções:
  --fast              shellcheck + unit size + bats + gitleaks + rewrites + semgrep + ci-parity
  --skip-semgrep      pula Semgrep (offline / dev rápido)
  --skip-zizmor       pula Zizmor
  --skip-actionlint   pula actionlint
  --skip-kp-tests     pula suite bats hermética
  --skip-gitleaks     pula Gitleaks
  --skip-osv-scanner  pula OSV dependency scan
  --skip-gosec        pula gosec (Go SAST)
  --skip-govulncheck  pula govulncheck (precisa de rede: DB vuln.go.dev)
  --skip-shellcheck   pula ShellCheck
  --skip-cross-compile pula evidência de cross-compile (issue #138).
                       KP_SKIP_CROSS_COMPILE=1 equivale a esta flag; sem a
                       variável o gate continua rodando.
  --print-go-toolchain  imprime o toolchain Go dos gates (KP_GO_MIN_TOOLCHAIN com +auto, ou o GOTOOLCHAIN do ambiente) e sai
  -h, --help          esta ajuda

Deps (apt): shellcheck, bats, parallel, pandoc
Deps (pipx ou PATH): zizmor==1.30.1, bandit==1.9.4, ruff==0.16.9
Deps (PATH ou pip --user): semgrep (omitir com --skip-semgrep)
Bins pinados (bootstrap em scripts/.cache/): gitleaks 8.30.1, actionlint 1.7.12, osv-scanner 2.6.0
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast) FAST=1 ;;
    --skip-semgrep) SKIP_SEMGREP=1; STAMP_OK=0 ;;
    --skip-zizmor) SKIP_ZIZMOR=1; STAMP_OK=0 ;;
    --skip-actionlint) SKIP_ACTIONLINT=1; STAMP_OK=0 ;;
    --skip-kp-tests) SKIP_KP_TESTS=1; STAMP_OK=0 ;;
    --skip-gitleaks) SKIP_GITLEAKS=1; STAMP_OK=0 ;;
    --skip-osv-scanner) SKIP_OSV=1; STAMP_OK=0 ;;
    --skip-shellcheck) SKIP_SHELLCHECK=1; STAMP_OK=0 ;;
    --skip-cross-compile) SKIP_CROSS_COMPILE=1; STAMP_OK=0 ;;
    --skip-gosec) SKIP_GOSEC=1; STAMP_OK=0 ;;
    --skip-govulncheck) SKIP_GOVULNCHECK=1; STAMP_OK=0 ;;
    --print-go-toolchain) echo "$GOTOOLCHAIN"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "check-all: opção desconhecida: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if (( FAST )); then
  # --fast skips gates. A green fast run must not stamp. Only a complete
  # check-all, with no --fast and no --skip-*, writes kp-pre-push-ok.
  STAMP_OK=0
  # Semgrep stays on. PR #354 went red on the CI Semgrep job after --fast
  # (and the pre-push hook) skipped it, and a formatter had moved the
  # nosemgrep comment off the line the rule matches.
  SKIP_ZIZMOR=1
  SKIP_ACTIONLINT=1
  SKIP_OSV=1
  # Cross-compiling 3 Rust crates with LTO+codegen-units=1 across several
  # target triples took several real minutes on this machine (2026-09-18)
  # -- CI parallelizes this as its own job, but check-all.sh runs gates
  # sequentially, so unlike CI it genuinely slows down the fast pre-push
  # loop this flag exists for.
  SKIP_CROSS_COMPILE=1
  SKIP_GOSEC=1
  SKIP_GOVULNCHECK=1
fi

# KP_SKIP_CROSS_COMPILE=1 is the same skip as --skip-cross-compile.
# Unset, or any other value, still runs the cross-compile evidence gate.
if [[ "${KP_SKIP_CROSS_COMPILE:-}" == "1" ]]; then
  SKIP_CROSS_COMPILE=1
  STAMP_OK=0
fi

clear_pre_push_stamp

# Run one gate and keep going. A bare "$@" under set -e aborts the script, so
# later gates never run. Calling the gate from if/|| also turns set -e off
# inside that function (bash 5.2), which would hide a failure in the middle of
# the gate. The subshell keeps set -e for the gate body. gate itself returns 0
# so the caller does not die; failures accumulate in FAILED_GATES.
gate() {
  local name="$1"
  shift
  local rc
  echo "[check-all] === ${name} ==="
  set +e
  (
    set -e
    "$@"
  )
  rc=$?
  set -e
  if (( rc == 0 )); then
    echo "[check-all] OK: ${name}"
    return 0
  fi
  echo "[check-all] FAIL: ${name} (exit ${rc})" >&2
  FAILED_GATES+=("$name")
  return 0
}

run_shellcheck() {
  kp_gate_shellcheck --all
}

run_python_dispatch() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  python3 -m unittest discover -s "$REPO_ROOT/pywrap/tests" -p 'test_*.py' -v
}

run_python_repo_tests() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  # Includes docs bilingual guards (test_docs_bilingual_policy, test_docs_pt_br_locale).
  python3 -m unittest discover -s "$REPO_ROOT/tests" -p 'test_*.py' -v
}

run_ruff_python() {
  kp_gate_ruff_check --all
  kp_gate_ruff_format --all
}

run_bandit_python() {
  kp_gate_bandit --all
}

run_plans_drift() {
  kp_gate_plans_hub --all
  kp_gate_plans_stats --all
}

run_case_collisions() {
  chmod +x scripts/check-case-collisions.sh
  ./scripts/check-case-collisions.sh "$REPO_ROOT"
}

run_unit_size() {
  # ADR-0023: no source file past 1,200 lines unless listed in scripts/unit-size-exceptions.tsv.
  ./scripts/check-unit-size.sh "$REPO_ROOT"
}

run_kp_tests() {
  kp_require_cmd bats "sudo apt install bats" || return 1
  # run-kp-tests.sh runs the bats files in parallel; KP_BATS_JOBS=1 opts out and needs no parallel.
  [[ "${KP_BATS_JOBS:-}" == "1" ]] || kp_require_cmd parallel "sudo apt install parallel (or KP_BATS_JOBS=1)" || return 1
  kp_require_cmd pandoc "sudo apt install pandoc (kp-publish tests)" || return 1
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/build-native-bins.sh scripts/run-kp-tests.sh
  ./scripts/build-native-bins.sh
  ./scripts/run-kp-tests.sh
}

run_gitleaks() {
  kp_ensure_gitleaks || {
    echo "check-all: gitleaks indisponível (~/.local/bin ou scripts/.cache/)" >&2
    return 1
  }
  "$REPO_ROOT/scripts/gitleaks-canary.sh"
  gitleaks git . --no-banner --redact --exit-code 1
}

run_osv_scanner() {
  kp_ensure_osv_scanner || return 1
  osv-scanner scan source -r "$REPO_ROOT"
}

# Pinned, hermetic (go run tool@PIN) — never @latest. Lockstep with T14
# (squirrel/license-studio) per data-boar-shared#79 / #313.
GOSEC_PIN="v2.29.0"        # >= v2.29 required for Go 1.24+ toolchain.
GOVULNCHECK_PIN="v1.8.0"   # current golang.org/x/vuln.

# gosec over every go module (go/* + tui). Findings are either fixed or carry an
# auditable inline #nosec reason (#315); a new bare finding fails the gate.
run_gosec() {
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  local dir rc=0
  for dir in "$REPO_ROOT"/go/*/ "$REPO_ROOT"/tui/; do
    [[ -f "${dir}go.mod" ]] || continue
    ( cd "$dir" && go run "github.com/securego/gosec/v2/cmd/gosec@${GOSEC_PIN}" -quiet -exclude-generated ./... ) || rc=1
  done
  return $rc
}

# govulncheck over every go module. Fetches the vuln DB from vuln.go.dev, so it
# needs network — skip with --skip-govulncheck offline / air-gapped.
run_govulncheck() {
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  local dir rc=0
  for dir in "$REPO_ROOT"/go/*/ "$REPO_ROOT"/tui/; do
    [[ -f "${dir}go.mod" ]] || continue
    ( cd "$dir" && go run "golang.org/x/vuln/cmd/govulncheck@${GOVULNCHECK_PIN}" ./... ) || rc=1
  done
  return $rc
}

run_actionlint() {
  kp_ensure_actionlint || return 1
  actionlint -color
}

run_zizmor() {
  kp_ensure_zizmor || return 1
  zizmor .github/workflows
}

run_semgrep() {
  kp_ensure_semgrep || return 1
  semgrep scan \
    --config p/ci \
    --config p/security-audit \
    --config p/secrets \
    --config p/owasp-top-ten \
    --error \
    --exclude .git
}

# Rewrite crates only (ADR-0008 / #124). tui/ has its own go.mod; tests/fixtures
# may contain a tiny Cargo crate used as a fixture — those are not these gates.
kp_has_go_rewrite() {
  compgen -G "$REPO_ROOT/go/*/go.mod" >/dev/null
}

kp_has_rust_rewrite() {
  compgen -G "$REPO_ROOT/rust/*/Cargo.toml" >/dev/null
}

kp_has_fpc_rewrite() {
  [[ -f "$REPO_ROOT/fpc/tests/run_fpc_tests.pas" ]]
}

run_kpadapter_race() {
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  local dir="$REPO_ROOT/go/kpadapter"
  [[ -f "${dir}/go.mod" ]] || return 0
  (
    cd "$dir"
    local probe_out probe_rc
    set +e
    probe_out="$(go test -race -run=^$ . 2>&1)"
    probe_rc=$?
    set -e
    if (( probe_rc != 0 )); then
      if [[ "$probe_out" == *"requires cgo"* ]] \
        || [[ "$probe_out" == *"race/build mode is only supported"* ]] \
        || [[ "$probe_out" == *"race is not supported"* ]]; then
        echo "check-all: SKIP go test -race (go/kpadapter): ${probe_out%%$'\n'*}" >&2
        return 0
      fi
      echo "$probe_out" >&2
      return 1
    fi
    go test -race ./...
  )
}

run_injection_corpus_gates() {
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  (
    cd "$REPO_ROOT/go/kpinject"
    KP_TEST_REQUIRE_NATIVES=1 go test ./...
  )
  (
    cd "$REPO_ROOT/go/kp-code-security"
    KP_TEST_REQUIRE_NATIVES=1 go test -run 'Test(Run_injection|Observable_)' ./...
  )
}

run_go_rewrite() {
  kp_require_cmd go "instale a toolchain Go (https://go.dev/dl/)" || return 1
  local dir
  for dir in "$REPO_ROOT"/go/*/ "$REPO_ROOT"/tui/; do
    [[ -f "${dir}go.mod" ]] || continue
    (
      cd "$dir"
      go build .
      # the local gate never skips a probe of a compiled entrypoint silently (the go job of CI builds no FPC)
      KP_TEST_REQUIRE_NATIVES=1 go test ./...
      if [[ "$(basename "$dir")" == "kp-license-check" ]]; then
        go test -tags licensetest ./...
      fi
      go vet ./...
      unformatted=$(gofmt -l .)
      if [[ -n "$unformatted" ]]; then
        echo "check-all: gofmt encontrou arquivos não formatados em ${dir}:" >&2
        echo "$unformatted" >&2
        echo "  rode: gofmt -w ." >&2
        exit 1
      fi
    )
  done
}

run_cargo_rewrite() {
  kp_require_cmd cargo "instale rustup + cargo; para binário estático: rustup target add x86_64-unknown-linux-musl" || return 1
  case "$(command -v cargo)" in
    */tests/fixtures/bin-stubs/*)
      echo "check-all: cargo no PATH é o stub hermético dos bats — restaure PATH (ex.: ~/.cargo/bin)" >&2
      return 1
      ;;
  esac
  local dir
  for dir in "$REPO_ROOT"/rust/*/ ; do
    [[ -f "${dir}Cargo.toml" ]] || continue
    (
      cd "$dir" || exit 1
      cargo test && cargo fmt --check && cargo clippy --all-targets -- -D warnings
    ) || return 1
  done
}

run_fpc_rewrite() {
  kp_require_cmd fpc "sudo apt install fp-compiler fp-units-fcl" || return 1
  (
    cd "$REPO_ROOT/fpc/tests"
    units="$(mktemp -d)"
    fpc -Mobjfpc -Scghi -O1 -B -dKP_LICENSE_TEST_OVERRIDE -Fu"$REPO_ROOT/fpc/common" -FU"$units" -FE. run_fpc_tests.pas
    # Own TMPDIR: a test that leaves anything behind fails the gate (#461, #463).
    kp_run_tmp_hygiene "fpcunit" ./run_fpc_tests --all --format=plain
    rm -rf "$units"
    "$REPO_ROOT/scripts/license-override-rebuild.sh"
  )
}

# The local suites above run on this machine's PATH. ci-parity repeats the
# three jobs that went red on a runner: PATH comes from security.yml plus the
# Ubuntu 24.04 image, and the tree's parent has no license-studio sibling.
run_ci_parity() {
  chmod +x "$REPO_ROOT/scripts/ci-parity.sh"
  "$REPO_ROOT/scripts/ci-parity.sh"
}

# run_cross_compile mirrors security.yml's "cross-compile-smoke" job (issue
# #138) -- found missing from this local gate entirely during a 2026-09-18
# audit of CI parity: everything else in that workflow had a local mirror
# here, this one didn't. Only closes the CROSS-COMPILE half of that job;
# host-run-matrix's real multi-OS legs (windows-latest, macos-15) cannot be
# mirrored on a single Linux machine and stay CI-only by nature, not by
# oversight.
run_cross_compile() {
  kp_require_cmd go "https://go.dev/dl/" || return 1
  "$REPO_ROOT/scripts/cross-compile-kp.sh"
}

run_generate_sbom() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  kp_require_cmd go "https://go.dev/dl/" || return 1
  chmod +x scripts/generate-sbom.sh
  ./scripts/generate-sbom.sh
}

run_check_sbom() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/check-sbom.sh
  ./scripts/check-sbom.sh
}

run_emit_provenance() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/emit-provenance.sh
  ./scripts/emit-provenance.sh
}

run_verify_provenance() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/verify-provenance.sh
  ./scripts/verify-provenance.sh
}

run_verify_slsa() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/verify-slsa.sh
  ./scripts/verify-slsa.sh
}

run_check_man() {
  kp_require_cmd python3 "sudo apt install python3" || return 1
  chmod +x scripts/check-man.sh scripts/render-kp-man.py
  ./scripts/check-man.sh
}

run_git_hooks_installed() {
  kp_run_git_hooks_installed_gate "$REPO_ROOT"
}

START=$SECONDS

gate "git hooks installed" run_git_hooks_installed
(( SKIP_SHELLCHECK )) || gate "ShellCheck" run_shellcheck
gate "generate-sbom" run_generate_sbom
gate "check-sbom" run_check_sbom
gate "emit-provenance" run_emit_provenance
gate "verify-provenance" run_verify_provenance
gate "verify-slsa" run_verify_slsa
gate "man pages + bash completion (issue #199)" run_check_man
gate "python dispatch (unittest)" run_python_dispatch
gate "python guard tests (tests/)" run_python_repo_tests
gate "ruff (python)" run_ruff_python
gate "bandit (python)" run_bandit_python
gate "plans hub + dashboard in sync" run_plans_drift
gate "case-insensitive filename collisions" run_case_collisions
gate "unit size limit (ADR-0023)" run_unit_size
(( SKIP_KP_TESTS )) || gate "kp-* hermetic (bats)" run_kp_tests
if kp_has_go_rewrite; then
  gate "go test+vet+fmt (go/*, tui)" run_go_rewrite
  gate "injection corpus regression (kpinject + observables)" run_injection_corpus_gates
  gate "go test -race (go/kpadapter)" run_kpadapter_race
  (( SKIP_GOSEC )) || gate "gosec (go/*, tui)" run_gosec
  (( SKIP_GOVULNCHECK )) || gate "govulncheck (go/*, tui)" run_govulncheck
fi
if kp_has_rust_rewrite; then
  gate "cargo test+fmt+clippy (rust/*)" run_cargo_rewrite
fi
if kp_has_fpc_rewrite; then
  gate "fpcunit (fpc/* local-only rewrites)" run_fpc_rewrite
fi
gate "ci parity (workflow PATH, no sibling checkout)" run_ci_parity
(( SKIP_GITLEAKS )) || gate "Gitleaks" run_gitleaks
(( SKIP_OSV )) || gate "OSV dependency scan" run_osv_scanner
(( SKIP_CROSS_COMPILE )) || gate "cross-compile evidence (issue #138)" run_cross_compile
if (( ! FAST && ! SKIP_ACTIONLINT )); then
  gate "actionlint" run_actionlint
fi
(( SKIP_ZIZMOR )) || gate "Zizmor" run_zizmor
(( SKIP_SEMGREP )) || gate "Semgrep" run_semgrep

ELAPSED=$((SECONDS - START))
if (( ${#FAILED_GATES[@]} > 0 )); then
  echo "[check-all] FALHOU em ${ELAPSED}s — ${#FAILED_GATES[@]} gate(s): ${FAILED_GATES[*]}" >&2
  exit 1
fi
echo "[check-all] concluído em ${ELAPSED}s — todos os gates selecionados passaram."
if (( STAMP_OK )); then
  write_pre_push_stamp full
else
  write_pre_push_stamp skipped
fi
exit 0
