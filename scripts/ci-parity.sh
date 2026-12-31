#!/usr/bin/env bash
# ci-parity.sh — local room for the CI jobs that do not see this machine's PATH.
#
# A binary is linked only when one of these names it:
#   1. The Ubuntu 24.04 runner image (ubuntu-latest until November 2026).
#      Source: actions/runner-images Ubuntu2404-Readme.md, image 20260927.320.1.
#      That image ships shellcheck 0.9.0 and GitHub CLI 2.101.0, plus Go and Rust.
#      It does not list gitleaks, bandit, ruff, or semgrep.
#   2. An apt package, setup-go, or rust-toolchain step in
#      .github/workflows/security.yml for the job being mirrored.
#
# There is no exclusion list. A host binary that the image and the workflow
# both omit stays off the room PATH.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORKFLOW="$ROOT/.github/workflows/security.yml"

# Apt packages the Ubuntu 24.04 runner image already has. ubuntu-latest stays
# on that image until November 2026 (actions/runner-images). shellcheck and gh
# are in this set. gitleaks, bandit, ruff, and semgrep are not.
# Binaries come from `dpkg -L`, so a new coreutils name is not a hand list.
# The python3 metapackage does not own /usr/bin/python3; python3-minimal does.
IMAGE_PACKAGES=(
  bash dash coreutils diffutils findutils grep sed gawk
  debianutils bsdutils util-linux procps tar gzip make file
  git curl python3 python3-minimal jq shellcheck gh openssl
  binutils gcc gcc-14 gcc-x86-64-linux-gnu gcc-14-x86-64-linux-gnu
)
# setup-go and rust-toolchain publish these outside apt.
IMAGE_TOOLCHAINS=(go gofmt cargo rustc)

usage() {
  cat <<'EOF'
Uso: ./scripts/ci-parity.sh [--print-path JOB]
     ./scripts/ci-parity.sh --prove-negation
     ./scripts/ci-parity.sh --prove-isolation

Sem argumentos, cria uma sala cujo pai não tem license-studio-main e roda
os três jobs que ficaram vermelhos na PR #407: go test+vet+fmt, fpcunit e bats.
O PATH de cada job sai do workflow mais a imagem ubuntu-24.04.

--print-path JOB   imprime o diretório de PATH daquele job e sai.
--prove-negation   reintroduz o replace sem vendor e o Which('bandit'), tira o
                   stub do kp-issue-prep e exige que esses três testes falhem.
--prove-isolation  cria um artefato de build simulado, refaz a árvore do job e
                   exige que o artefato não apareça na árvore nova.
EOF
}

host_home="${HOME}"
# run-kp-tests.sh creates the run's TMPDIR under BATS_TMPDIR, else under
# $HOME/.cache/bats-tmp (keen-platypus#463). The room sets HOME to an empty dir
# on /tmp; pass the host cache so the suite does not fill the tmpfs. The
# runner's own HOME is a real disk.
HOST_BATS_TMPDIR="${BATS_TMPDIR:-${host_home}/.cache/bats-tmp}"

host_lookup() {
  local name="$1" dir
  local -a dirs=(/usr/bin /bin /usr/local/bin)
  if [[ -d "${host_home}/.cargo/bin" ]]; then
    dirs+=("${host_home}/.cargo/bin")
  fi
  for dir in /usr/lib/go-*/bin /usr/local/go/bin; do
    [[ -d "$dir" ]] || continue
    dirs+=("$dir")
  done
  for dir in "${dirs[@]}"; do
    if [[ -x "$dir/$name" ]]; then
      printf '%s\n' "$dir/$name"
      return 0
    fi
  done
  return 1
}

link_bin() {
  local dest="$1" name="$2" src
  if ! src="$(host_lookup "$name")"; then
    echo "ci-parity: binário ausente nesta máquina: $name" >&2
    return 1
  fi
  ln -sfn "$src" "$dest/$name"
}

link_image_packages() {
  local dest="$1" pkg path base
  for pkg in "${IMAGE_PACKAGES[@]}"; do
    if ! dpkg -s "$pkg" >/dev/null 2>&1; then
      echo "ci-parity: pacote da imagem ausente nesta máquina: $pkg" >&2
      return 1
    fi
    while IFS= read -r path; do
      [[ -f "$path" && -x "$path" ]] || continue
      base="$(basename "$path")"
      ln -sfn "$path" "$dest/$base"
    done < <(dpkg -L "$pkg")
  done
  for base in "${IMAGE_TOOLCHAINS[@]}"; do
    link_bin "$dest" "$base"
  done
}

# True when a hop of the symlink chain of $2 is already in the room $1. The last hop is not enough: the
# runner has cc -> alternatives/cc -> gcc -> gcc-13, and the room holds gcc from the gcc package.
chain_meets_room() {
  local dest="$1" path="$2" next i
  for ((i = 0; i < 8; i++)); do
    [[ -L "$path" ]] || return 1
    next="$(readlink "$path")"
    if [[ "$next" != /* ]]; then
      next="$(dirname "$path")/$next"
    fi
    path="$next"
    [[ ! -e "$dest/$(basename "$path")" ]] || return 0
  done
  return 1
}

link_image_alternatives() {
  local dest="$1" dir entry
  for dir in /usr/bin /bin; do
    [[ -d "$dir" ]] || continue
    for entry in "$dir"/*; do
      [[ -L "$entry" && -x "$entry" ]] || continue
      chain_meets_room "$dest" "$entry" || continue
      ln -sfn "$entry" "$dest/$(basename "$entry")"
    done
  done
}

link_dpkg_executables() {
  local dest="$1" pkg="$2" path base
  while IFS= read -r path; do
    [[ -f "$path" && -x "$path" ]] || continue
    base="$(basename "$path")"
    # dpkg -L bats lists both /usr/bin/bats and libexec/bats-core/bats.
    # The libexec file expects bats_readlinkf from the /usr/bin wrapper.
    # Keep the /usr/bin or /bin name when both exist.
    if [[ -e "$dest/$base" && "$path" != /usr/bin/* && "$path" != /bin/* ]]; then
      continue
    fi
    ln -sfn "$path" "$dest/$base"
  done < <(dpkg -L "$pkg")
}

# The workflow's apt-get line pulls Depends too. fp-compiler does not ship
# ld; binutils does, and apt installs it with the compiler.
link_apt_install() {
  local dest="$1" root="$2" pkg dep found
  local -A seen=()
  local -a queue=()
  if ! apt-cache show "$root" >/dev/null 2>&1; then
    echo "ci-parity: pacote apt desconhecido no workflow: $root" >&2
    return 1
  fi
  if dpkg -s "$root" >/dev/null 2>&1; then
    seen[$root]=1
    queue+=("$root")
  else
    # A metapackage such as fp-compiler may be absent while its concrete
    # dependency (fp-compiler-3.2.2) is what this machine actually installed.
    found=0
    while IFS= read -r dep; do
      [[ -z "$dep" || "$dep" == \<* ]] && continue
      [[ -n "${seen[$dep]:-}" ]] && continue
      if dpkg -s "$dep" >/dev/null 2>&1; then
        seen[$dep]=1
        queue+=("$dep")
        found=1
      fi
    done < <(apt-cache depends --no-recommends --no-suggests --no-conflicts --no-breaks --no-replaces --no-enhances "$root" 2>/dev/null | awk '/^  Depends:/{print $2}')
    if ((found == 0)); then
      echo "ci-parity: pacote apt do workflow ausente nesta máquina: $root" >&2
      return 1
    fi
  fi
  while ((${#queue[@]} > 0)); do
    pkg="${queue[0]}"
    queue=("${queue[@]:1}")
    link_dpkg_executables "$dest" "$pkg"
    while IFS= read -r dep; do
      [[ -z "$dep" || "$dep" == \<* ]] && continue
      [[ -n "${seen[$dep]:-}" ]] && continue
      if ! dpkg -s "$dep" >/dev/null 2>&1; then
        echo "ci-parity: dependência apt ausente nesta máquina: $dep (exigida por $pkg)" >&2
        return 1
      fi
      seen[$dep]=1
      queue+=("$dep")
    done < <(apt-cache depends --no-recommends --no-suggests --no-conflicts --no-breaks --no-replaces --no-enhances "$pkg" 2>/dev/null | awk '/^  Depends:/{print $2}')
  done
}

parse_job() {
  local job="$1"
  python3 - "$WORKFLOW" "$job" <<'PY'
import sys
text = open(sys.argv[1], encoding="utf-8").read().splitlines()
job = sys.argv[2]
in_job = False
pkgs = []
uses_go = False
uses_rust = False
found = False
for line in text:
    if line.startswith("  ") and not line.startswith("   ") and line.rstrip().endswith(":"):
        name = line.strip()[:-1]
        if in_job and name != job:
            break
        in_job = name == job
        if in_job:
            found = True
        continue
    if not in_job:
        continue
    if "actions/setup-go@" in line:
        uses_go = True
    if "rust-toolchain@" in line:
        uses_rust = True
    if "apt-get install" in line and "-y" in line:
        tail = line.split("-y", 1)[1]
        pkgs.extend(tail.split())
if not found:
    sys.stderr.write(f"ci-parity: job ausente no workflow: {job}\n")
    sys.exit(1)
print("PKGS=" + " ".join(pkgs))
print("GO=" + ("1" if uses_go else "0"))
print("RUST=" + ("1" if uses_rust else "0"))
PY
}

build_room_path() {
  local job="$1" dest="$2" spec pkgs go rust bin
  mkdir -p "$dest"
  link_image_packages "$dest"
  spec="$(parse_job "$job")"
  pkgs="$(printf '%s\n' "$spec" | sed -n 's/^PKGS=//p')"
  go="$(printf '%s\n' "$spec" | sed -n 's/^GO=//p')"
  rust="$(printf '%s\n' "$spec" | sed -n 's/^RUST=//p')"
  local pkg_arr=()
  if [[ -n "$pkgs" ]]; then
    read -r -a pkg_arr <<<"$pkgs"
  fi
  for bin in "${pkg_arr[@]}"; do
    link_apt_install "$dest" "$bin"
  done
  if [[ "$go" == "1" ]]; then
    link_bin "$dest" go
  fi
  if [[ "$rust" == "1" ]]; then
    link_bin "$dest" cargo
    link_bin "$dest" rustc
  fi
  # /usr/bin/awk is an alternatives symlink to gawk. dpkg -L does not list it.
  # Any /usr/bin or /bin symlink whose final target is already in the room
  # gets the same name the image puts on PATH. Run last so apt Depends count.
  link_image_alternatives "$dest"
  printf '%s\n' "$dest"
}

room_env() {
  local path_dir="$1"
  export HOME="$ROOM_HOME"
  export PATH="$path_dir"
  export GOCACHE="$ROOM_GOCACHE"
  if [[ -n "${HOST_GOMODCACHE:-}" ]]; then
    export GOMODCACHE="$HOST_GOMODCACHE"
  fi
  unset GOPATH
  # cargo on this machine is a rustup proxy. An empty HOME makes rustup
  # report that no default toolchain is configured. The toolchain itself
  # stays the host one, which is what the runner's rust-toolchain step is.
  if [[ -d "${host_home}/.rustup" ]]; then
    export RUSTUP_HOME="${host_home}/.rustup"
  fi
  if [[ -d "${host_home}/.cargo" ]]; then
    export CARGO_HOME="${host_home}/.cargo"
  fi
}

run_go_job() {
  fresh_src
  local dir
  room_env "$PATH_GO"
  for dir in "$SRC"/go/*/ "$SRC"/tui/; do
    [[ -f "${dir}go.mod" ]] || continue
    echo "ci-parity: go ${dir#"$SRC"/}"
    (
      cd "$dir"
      go build .
      go test ./...
      go vet ./...
      unformatted="$(gofmt -l .)"
      if [[ -n "$unformatted" ]]; then
        echo "ci-parity: gofmt encontrou arquivos não formatados em ${dir}:" >&2
        echo "$unformatted" >&2
        exit 1
      fi
    )
  done
}

run_fpc_job() {
  fresh_src
  room_env "$PATH_FPC"
  echo "ci-parity: fpcunit"
  (
    cd "$SRC/fpc/tests"
    units="$(mktemp -d)"
    fpc -Mobjfpc -Scghi -O1 -B -dKP_LICENSE_TEST_OVERRIDE -Fu"$SRC/fpc/common" -FU"$units" -FE. run_fpc_tests.pas
    # shellcheck source=scripts/lib/kp-tmp-hygiene.sh
    source "$SRC/scripts/lib/kp-tmp-hygiene.sh"
    # Own TMPDIR: a test that leaves anything behind fails the job (#461, #463).
    kp_run_tmp_hygiene "ci-parity fpcunit" ./run_fpc_tests --all --format=plain
    "$SRC/scripts/license-override-rebuild.sh"
    rm -rf "$units"
  )
}

run_bats_job() {
  fresh_src
  room_env "$PATH_BATS"
  export BATS_TMPDIR="$HOST_BATS_TMPDIR"
  mkdir -p "$BATS_TMPDIR"
  echo "ci-parity: bats"
  (
    cd "$SRC"
    mkdir -p scripts/.cache
    cp -p "$ROOT/scripts/.cache/gitleaks" scripts/.cache/gitleaks
    chmod +x scripts/build-native-bins.sh scripts/run-kp-tests.sh
    ./scripts/build-native-bins.sh
    ./scripts/run-kp-tests.sh
  )
}

run_case_collisions() {
  fresh_src
  room_env "$PATH_BATS"
  echo "ci-parity: case-insensitive filename collisions"
  (
    cd "$SRC"
    chmod +x scripts/check-case-collisions.sh
    ./scripts/check-case-collisions.sh "$SRC"
  )
}

prove_negation() {
  local src="$1"
  python3 - "$src" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
go = root / "go/kpbuildstamp/bins_test.go"
text = go.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)
out = []
found = False
i = 0
while i < len(lines):
    if 'mod := "-mod=readonly"' in lines[i] and not found:
        while i < len(lines) and "GOFLAGS=" not in lines[i]:
            i += 1
        if i >= len(lines):
            sys.stderr.write("ci-parity: prova não achou o build com vendor\n")
            sys.exit(2)
        indent = lines[i][: len(lines[i]) - len(lines[i].lstrip(" \t"))]
        out.append(indent + 'cmd.Env = append(os.Environ(), "GOFLAGS=-mod=readonly")\n')
        found = True
        i += 1
        continue
    out.append(lines[i])
    i += 1
if not found:
    sys.stderr.write("ci-parity: prova não achou o build com vendor\n")
    sys.exit(2)
go.write_text("".join(out), encoding="utf-8")
pas = root / "fpc/tests/testkpcodereview.pas"
body = pas.read_text(encoding="utf-8")
needle = "  Work := IncludeTrailingPathDelimiter(GetTempDir) + 'kp-bandit-shebang-' +"
insert = "  AssertTrue('bandit is installed', Which('bandit') <> '');\n" + needle
if needle not in body:
    sys.stderr.write("ci-parity: prova não achou o teste do bandit\n")
    sys.exit(2)
pas.write_text(body.replace(needle, insert, 1), encoding="utf-8")
stub_pas = root / "fpc/tests/testkpreviewphased.pas"
stub_body = stub_pas.read_text(encoding="utf-8")
stub_block = (
    "  WriteExec(IncludeTrailingPathDelimiter(Dir) + \'kp-issue-prep\',\n"
    "    \'#!/bin/sh\' + LineEnding +\n"
    "    \'/bin/cat \"$KP_STUB_DIR/prep-issue.json\"\' + LineEnding +\n"
    "    \'exit 0\' + LineEnding);\n"
)
if stub_body.count(stub_block) != 1:
    sys.stderr.write("ci-parity: prova não achou o stub do kp-issue-prep\n")
    sys.exit(2)
stub_pas.write_text(stub_body.replace(stub_block, "", 1), encoding="utf-8")
PY
  local go_rc=0 fpc_rc=0 issue_rc=0 issue_out
  room_env "$PATH_GO"
  (
    cd "$src/go/kpbuildstamp"
    go test -count=1 -run 'TestEveryGoBinaryPrintsEmbeddedStamp/kp-license-check' .
  ) || go_rc=$?
  room_env "$PATH_FPC"
  (
    cd "$src/fpc/tests"
    units="$(mktemp -d)"
    fpc -Mobjfpc -Scghi -O1 -B -dKP_LICENSE_TEST_OVERRIDE -Fu"$src/fpc/common" -FU"$units" -FE. run_fpc_tests.pas
    rc=0
    ./run_fpc_tests --suite=TTestCodeReview --format=plain || rc=$?
    rm -rf "$units"
    exit "$rc"
  ) || fpc_rc=$?
  issue_out="$(cd "$src/fpc/tests" && ./run_fpc_tests --suite=TTestReviewPhased.TestGhStderrNoiseIssueMode --format=plain 2>&1)" || issue_rc=$?
  if ! grep -q 'kp-issue-prep não encontrado' <<<"$issue_out"; then
    issue_rc=0
  fi
  if (( go_rc == 0 || fpc_rc == 0 || issue_rc == 0 )); then
    echo "ci-parity: prova por negação falhou (go=$go_rc fpc=$fpc_rc issue=$issue_rc); os três testes tinham de ficar vermelhos" >&2
    return 1
  fi
  echo "ci-parity: prova por negação ok (replace sem vendor, Which(bandit) e stub do kp-issue-prep ficaram vermelhos)"
}

fresh_src() {
  # Remove a árvore anterior, se SRC já existe.
  if [[ -n "${SRC:-}" ]]; then
    git -C "$ROOT" worktree remove --force "$SRC" >/dev/null 2>&1 || true
  fi
  # Garanta que a pasta sumiu antes de recriar.
  if [[ -d "$SRC" ]]; then
    rm -rf "$SRC"
  fi
  # Cria um worktree novo e destacado no HEAD. O --force vale só para este
  # caminho: um registro órfão (o remove falhou e a pasta sumiu) faria o add
  # falhar, e um prune global mexeria nos outros worktrees do clone.
  git -C "$ROOT" worktree add --force --detach "$ROOM_PARENT/src" HEAD
  SRC="$ROOM_PARENT/src"
  # A sala tem de ver as correções ainda não commitadas; um worktree só do HEAD retestaria o commit vermelho.
  if [[ -n "$(git -C "$ROOT" diff HEAD)" ]]; then
    git -C "$ROOT" diff HEAD | git -C "$SRC" apply --whitespace=nowarn
  fi
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "${1:-}" == "--print-path" ]]; then
  job="${2:-}"
  if [[ -z "$job" ]]; then
    echo "ci-parity: --print-path exige o id do job" >&2
    exit 2
  fi
  if [[ $# -gt 2 ]]; then
    echo "ci-parity: argumento inesperado: $3" >&2
    usage >&2
    exit 2
  fi
  dest="$(mktemp -d "${TMPDIR:-/tmp}/kp-ci-parity-path.XXXXXX")"
  build_room_path "$job" "$dest"
  exit 0
fi

if [[ $# -gt 0 && "$1" != "--prove-isolation" && "$1" != "--prove-negation" ]]; then
  echo "ci-parity: opção desconhecida: $1" >&2
  usage >&2
  exit 2
fi

if [[ $# -gt 1 ]]; then
  echo "ci-parity: argumento inesperado: $2" >&2
  usage >&2
  exit 2
fi

HOST_GOMODCACHE="$(go env GOMODCACHE 2>/dev/null || true)"
ROOM_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/kp-ci-parity.XXXXXX")"
SRC=""
cleanup() {
  if [[ -n "${SRC:-}" ]]; then
    git -C "$ROOT" worktree remove --force "$SRC" >/dev/null 2>&1 || true
  fi
  case "${ROOM_PARENT:-}" in
    *"/kp-ci-parity."*)
      # Go marks module cache dirs read-only. rm -rf then returns
      # Permission denied and the room stays behind.
      chmod -R u+w "$ROOM_PARENT" 2>/dev/null || true
      rm -rf "$ROOM_PARENT"
      ;;
  esac
}
trap cleanup EXIT
ROOM_HOME="$ROOM_PARENT/home"
ROOM_GOCACHE="$ROOM_PARENT/gocache"
mkdir -p "$ROOM_HOME" "$ROOM_GOCACHE"
if [[ -e "$ROOM_PARENT/license-studio-main" ]]; then
  echo "ci-parity: a sala não pode ter license-studio-main ao lado" >&2
  exit 1
fi

fresh_src

if [[ "${1:-}" == "--prove-isolation" ]]; then
  # Cria um artefato de build simulado após o primeiro fresh_src
  mkdir -p "$SRC/go/kp-issue-prep"
  touch "$SRC/go/kp-issue-prep/kp-issue-prep"
  # Chama fresh_src novamente para criar árvore isolada
  fresh_src
  # Verifica se o artefato persiste na nova árvore
  if [[ -f "$SRC/go/kp-issue-prep/kp-issue-prep" ]]; then
    echo "ci-parity: o artefato do job anterior continua visível" >&2
    exit 1
  else
    echo "ci-parity: isolação provada"
    exit 0
  fi
fi

PATH_GO="$(build_room_path go-rewrite "$ROOM_PARENT/path-go")"
PATH_FPC="$(build_room_path fpc-rewrite "$ROOM_PARENT/path-fpc")"
PATH_BATS="$(build_room_path kp-bins-hermetic "$ROOM_PARENT/path-bats")"

if [[ "${1:-}" == "--prove-negation" ]]; then
  prove_negation "$SRC"
  exit 0
fi

run_go_job
run_fpc_job
run_bats_job
run_case_collisions
echo "ci-parity: os três jobs passaram na sala limpa"
