#!/usr/bin/env bash
# Hermetic Quati inv.ps1 stub — emite JSONL mínimo com excerpt (issue #151).
set -euo pipefail
OUTPUT_BASE=""
PATH_SRC=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -Path) PATH_SRC="$2"; shift 2 ;;
    -OutputBase) OUTPUT_BASE="$2"; shift 2 ;;
    -Formats|-IncludeContent) shift; [[ $# -gt 0 && "$1" != -* ]] && shift || true ;;
    *) shift ;;
  esac
done
[[ -n "$OUTPUT_BASE" ]] || { echo "quati-inv stub: -OutputBase obrigatório" >&2; exit 1; }
cat >"${OUTPUT_BASE}.jsonl" <<EOF
{"type":"meta","root":"${PATH_SRC:-fixture}"}
{"type":"file","relPath":"report.md","fullName":"${PATH_SRC:-fixture}/report.md","excerptStatus":"EXCERPT_OK","excerpt":"CVE-2024-6387 OpenSSH regreSSHion lab finding"}
EOF
