# ADR 0018 — License pre-flight is convenience

- **Status:** Accepted
- **Date (UTC):** 2026-10-10
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-10-10:** Accepted — ratificado 2026-10-10.
- **2026-10-10:** Proposed — issue
  [#226](https://github.com/FabioLeitao/keen-platypus-share/issues/226). The grant value
  `licensed` is [#228](https://github.com/FabioLeitao/keen-platypus-share/issues/228).

## Context

`kp-license-check` answers whether a token is valid now. A release binary was
reading `KP_LICENSE_CHECK_BIN`, so a tree under test could point that check at a
stub. sage-remora has no `sage` launcher. The flow is `clojure` in the checkout
named by `KP_SAGE_REMORA_DIR`.

## Decision

1. A release build ignores `KP_LICENSE_CHECK_BIN`. A build with
   `-dKP_LICENSE_TEST_OVERRIDE` still reads it. `scripts/run-kp-tests.sh` sets
   `KP_LICENSE_TEST_BUILD=1` for that build.
2. A release build still reads `KP_SAGE_REMORA_DIR`. `KP_SAGE_BIN` and `PATH`
   still choose what runs when that directory is unset.
3. Every release compile passes `-B` (`scripts/lib/kp-fpc-flags.sh`).
4. The pre-flight is convenience. The gate is the service, sage-remora#91.
   This is not a tamper check and it is not level 1 or 2. `#223` stays out.

## Residual

The release still reads `KP_SAGE_REMORA_DIR`. `KP_SAGE_BIN` and `PATH` still
choose what runs when that directory is unset. sage-remora has no `sage`
launcher. That launcher is
[sage-remora#92](https://github.com/DataBoar/sage-remora/issues/92).

## Consequences

After the hermetic suite, `bin/` is the test build for the license-check stub.
`./scripts/build-native-bins.sh` with `KP_LICENSE_TEST_BUILD` unset is the
release build, and that build still honors `KP_SAGE_REMORA_DIR`.
