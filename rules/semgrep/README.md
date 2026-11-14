# KP vendored Semgrep rules (advisory)

These YAML rules are **authored by the keen-platypus project** for the code-security
mission presence-vs-validity advisory pack (#232). They are not copied from the
public Semgrep rule registry or `semgrep-rules` repository.

**License:** same as the repository root (see the repo `LICENSE` / SPDX identifier in
`go.mod` and GitHub metadata).

**Scope:** advisory SAST only — findings ask whether a value was validated, not that a
vulnerability is proven. See `docs/plans/PLAN_KP_CODE_SECURITY_MISSION.md` (presence-vs-validity pack).

**Integrity:** `rules/MANIFEST.sha256` pins every file under this directory. The Go
`kpadapter` semgrep adapter refuses to run when the manifest does not match (fail closed).

**Invocation policy:** adapters use `--metrics=off` and `--config` pointing at this
directory only — never `--config auto` or registry packs (`p/*`).
