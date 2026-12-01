# ADR 0017 — The harness binary comes from PATH, never from a pinned home path

- **Status:** Proposed
- **Date (UTC):** 2026-10-02
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-10-02:** Proposed — issue
  [#355](https://github.com/FabioLeitao/keen-platypus-share/issues/355). Operator rule the same day:
  any KP program that starts the harness uses the binary the operator put on `PATH`.

## Context

`KP_HARNESS_CMD` already names the harness (`zero` when unset) and `Which` resolves that
name on `PATH` (`fpc/common/kpharnessinvoke.pas`). Three Pascal call sites did the opposite:
they preferred `$HOME/Projects/dev/zero/zero-patched` when that file existed, and
`zero-review` also honored `ZERO_REVIEW_BIN` before `PATH`. A spawned process does not see
shell aliases, so that pin selected a different binary than the operator's interactive
`zero`.

## Decision

1. Precedence is `KP_HARNESS_CMD` (explicit override: a `PATH` name or a path the operator
   set) then `zero` on `PATH`. Production code must not contain a home-directory harness
   path (`Projects/dev/zero`, `ZERO_REVIEW_BIN`, `.nvm/`).
2. `kpreview`, `kpvalidate`, and `kpzreview` resolve through `kpharnessinvoke`. They do not
   keep a second resolver.
3. The resolved binary is evidence, not a decision: absolute path, the first line of
   `--version`, and sha256. The line `kp-harness:` goes to stderr. When `kp-otel` sets
   `KP_HARNESS_EVIDENCE_FILE`, the same three fields are span attributes
   (`kp.harness.path`, `kp.harness.version`, `kp.harness.sha256`).
4. `KP_HARNESS_SHA256` is an opt-in pin. Unset means KP does not check the digest. Set and
   mismatched means the invoke fails.

## Consequences

A checkout that used to pick `zero-patched` because the file existed now picks whatever
`PATH` resolves. The operator who wants that build puts it on `PATH` or sets
`KP_HARNESS_CMD`. Refs #50, #251, #280, #355.
