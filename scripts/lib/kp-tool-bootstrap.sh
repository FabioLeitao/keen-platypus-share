#!/usr/bin/env bash
# Resolve or bootstrap local tools mirroring .github/workflows/security.yml pins.
set -Eeuo pipefail

KP_BOOTSTRAP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KP_CACHE_DIR="${KP_CACHE_DIR:-${KP_BOOTSTRAP_DIR}/../.cache}"

kp_prepend_path() {
  local dir="$1"
  [[ -d "$dir" ]] || return 0
  case ":${PATH}:" in
    *":${dir}:"*) ;;
    *) export PATH="${dir}:${PATH}" ;;
  esac
}

kp_require_cmd() {
  local name="$1" hint="$2"
  if command -v "$name" >/dev/null 2>&1; then
    return 0
  fi
  echo "check-all: '$name' não encontrado no PATH — ${hint}" >&2
  return 1
}

kp_pip_user_install() {
  local spec="$1"
  if command -v pip3 >/dev/null 2>&1; then
    pip3 install --user --disable-pip-version-check --no-cache-dir "$spec"
    return $?
  fi
  if python3 -m pip --version >/dev/null 2>&1; then
    python3 -m pip install --user --disable-pip-version-check --no-cache-dir "$spec"
    return $?
  fi
  echo "check-all: pip indisponível (instale python3-pip ou use pip3 no PATH)" >&2
  return 1
}

# Prefer operator-local bins (venv ~/bin, ~/.local/bin, e.g. semgrep/gitleaks).
kp_prepend_path "${HOME}/bin"
kp_prepend_path "${HOME}/.local/bin"

kp_ensure_gitleaks() {
  local ver="8.30.1" base tarball bin
  # Presence alone isn't enough (real bug, 2026-09-14): a distro-packaged gitleaks on PATH
  # (e.g. Debian's, which predates the "gitleaks git ..." subcommand and reports
  # "version is set by build process") silently shadowed the pinned download here and broke
  # every `gitleaks git . ...` call below with "unknown command git". Only trust an
  # already-on-PATH gitleaks when it actually reports the pinned version.
  if command -v gitleaks >/dev/null 2>&1 && gitleaks version 2>/dev/null | grep -qF "$ver"; then
    return 0
  fi
  mkdir -p "$KP_CACHE_DIR"
  base="https://github.com/gitleaks/gitleaks/releases/download/v${ver}"
  tarball="gitleaks_${ver}_linux_x64.tar.gz"
  bin="${KP_CACHE_DIR}/gitleaks"
  if [[ ! -x "$bin" ]]; then
    echo "check-all: baixando gitleaks v${ver} para ${KP_CACHE_DIR}..." >&2
    curl -sSfL "${base}/${tarball}" -o "${KP_CACHE_DIR}/${tarball}"
    curl -sSfL "${base}/gitleaks_${ver}_checksums.txt" -o "${KP_CACHE_DIR}/gitleaks.sums"
    (
      cd "$KP_CACHE_DIR"
      grep " ${tarball}$" gitleaks.sums | sha256sum -c -
    )
    tar -xzf "${KP_CACHE_DIR}/${tarball}" -C "$KP_CACHE_DIR" gitleaks
    chmod +x "$bin"
  fi
  kp_prepend_path "$KP_CACHE_DIR"
  command -v gitleaks >/dev/null 2>&1
}

kp_ensure_actionlint() {
  if command -v actionlint >/dev/null 2>&1; then
    return 0
  fi
  local ver="1.7.12" base tarball bin
  mkdir -p "$KP_CACHE_DIR"
  base="https://github.com/rhysd/actionlint/releases/download/v${ver}"
  tarball="actionlint_${ver}_linux_amd64.tar.gz"
  bin="${KP_CACHE_DIR}/actionlint"
  if [[ ! -x "$bin" ]]; then
    echo "check-all: baixando actionlint v${ver} para ${KP_CACHE_DIR}..." >&2
    curl -sSfL "${base}/${tarball}" -o "${KP_CACHE_DIR}/${tarball}"
    curl -sSfL "${base}/actionlint_${ver}_checksums.txt" -o "${KP_CACHE_DIR}/actionlint.sums"
    (
      cd "$KP_CACHE_DIR"
      grep " ${tarball}$" actionlint.sums | sha256sum -c -
    )
    tar -xzf "${KP_CACHE_DIR}/${tarball}" -C "$KP_CACHE_DIR" actionlint
    chmod +x "$bin"
  fi
  kp_prepend_path "$KP_CACHE_DIR"
  command -v actionlint >/dev/null 2>&1
}

kp_ensure_osv_scanner() {
  local ver="2.6.0" base bin expected
  expected="ca69b3d3cd08f889a49dc0a383122f71cc528b83803671df5fd874d97485b108"
  if command -v osv-scanner >/dev/null 2>&1; then
    if osv-scanner --version 2>/dev/null | grep -qF "$ver"; then
      return 0
    fi
  fi
  mkdir -p "$KP_CACHE_DIR"
  base="https://github.com/google/osv-scanner/releases/download/v${ver}"
  bin="${KP_CACHE_DIR}/osv-scanner"
  if [[ ! -x "$bin" ]]; then
    echo "check-all: baixando osv-scanner v${ver} para ${KP_CACHE_DIR}..." >&2
    curl -sSfL "${base}/osv-scanner_linux_amd64" -o "${KP_CACHE_DIR}/osv-scanner.download"
    echo "${expected}  ${KP_CACHE_DIR}/osv-scanner.download" | sha256sum -c -
    mv "${KP_CACHE_DIR}/osv-scanner.download" "$bin"
    chmod +x "$bin"
  fi
  kp_prepend_path "$KP_CACHE_DIR"
  command -v osv-scanner >/dev/null 2>&1
}

kp_ensure_zizmor() {
  if command -v zizmor >/dev/null 2>&1; then
    return 0
  fi
  if command -v pipx >/dev/null 2>&1; then
    echo "check-all: instalando zizmor==1.30.1 (pipx, espelha CI sem PEP 668)..." >&2
    pipx install "zizmor==1.30.1" >&2
    kp_prepend_path "${HOME}/.local/bin"
    command -v zizmor >/dev/null 2>&1
    return $?
  fi
  echo "check-all: zizmor indisponível — instale com: pipx install zizmor==1.30.1" >&2
  return 1
}

kp_ensure_semgrep() {
  if command -v semgrep >/dev/null 2>&1; then
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    echo "check-all: python3 necessário para instalar semgrep (ou use --skip-semgrep)" >&2
    return 1
  fi
  echo "check-all: instalando semgrep (user pip) — pode demorar; use --skip-semgrep se offline..." >&2
  kp_pip_user_install "semgrep==1.178.0" >&2
  kp_prepend_path "${HOME}/.local/bin"
  kp_prepend_path "${HOME}/bin"
  command -v semgrep >/dev/null 2>&1
}
