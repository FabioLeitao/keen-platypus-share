# ADR 0025 — A helper binary comes from an absolute path or from PATH, never from the working directory

- **Status:** Proposed
- **Date (UTC):** 2026-12-30
- **Authors:** jcode (keen-platypus), at the operator's request
- **Deciders:** operador

## Status history

- **2026-12-30:** Proposed — issues #457 (dev repo issues #457) and
  #510 (dev repo issues #510). The epic applies the rule to the call
  sites of #457. It does not merge the locators; that is still #510.

## Context

The KP reviews repositories written by strangers, so its working directory is often hostile. A helper
named by a relative path, or found next to a bare `argv0`, is a file that the reviewed repository can
supply. #447 fixed this once in `kp-striker`, and #457 found the same defect in the Python dispatcher, in
`kp-stage4` and in the shared Go scanner package. #510 counts seven or more copies of the lookup, and each
copy has to remember the rule.

## Decision

1. An environment variable that names an executable (`KP_*_BIN`) holds an absolute path to an executable
   regular file, or is absent. Any other value is an error with a clear message, and nothing runs. The KP
   does not fall back to another location after a bad value. One exception stays as designed in task 2.3:
   `kp-striker` refuses a relative `KP_OTEL_BIN`, but with an absolute path that is not executable it warns
   and runs without telemetry. The Python dispatcher exits 2 in the same case. The operator decides whether
   the two should match.
2. Without the variable, the KP looks in its own installation and on `PATH`. The order between the two
   stays as each tool has it today; #510 decides whether to unify it.
3. A program called by bare name finds its installation through `PATH`. When `PATH` does not find it, the
   root is unknown and the caller refuses. It never uses the working directory.
4. A new call site uses the existing helper of its language, and does not add another copy.

## Consequences

- A relative value that used to work now fails with a message. The operator writes the absolute path.
- The rule has tests in each language. There is no parity test between languages until #510.
- A pipx install with a bundled binary does not read `KP_NATIVE_BIN`, so a bad value there is not reported.
- This ADR does not change ADR-0017: the harness still comes from `KP_HARNESS_CMD` or `PATH`.

## References

- [ADR-0017](ADR-0017-harness-binary-from-path.md)
- #447 (dev repo issues #447),
  #457 (dev repo issues #457),
  #510 (dev repo issues #510)
