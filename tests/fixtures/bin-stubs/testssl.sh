#!/usr/bin/env bash
# Hermetic testssl.sh stub — TLS posture + tshark verify correlation (issue #77).
set -euo pipefail

target="${@: -1}"
cipher="${KP_TESTSSL_STUB_CIPHER:-TLS_AES_256_GCM_SHA384}"
cn="${KP_TESTSSL_STUB_CN:-localhost}"

cat <<EOF
Testing SSL/TLS connectivity to $target

 Common Name (CN)       $cn
 Negotiated cipher      $cipher
EOF
exit 0
