# Code-security deterministic adapters (`go/kpadapter`)

**Português (Brasil):** [CODE_SECURITY_ADAPTERS.pt_BR.md](CODE_SECURITY_ADAPTERS.pt_BR.md)

Library-only adapters for issue #232 (dev repo issues #232): each tool
normalizes stdout (or report files) into the run receipt finding schema
([`RECEIPT_SCHEMA.md`](RECEIPT_SCHEMA.md)). Inventory signals select which rows run
([`INVENTORY_SCHEMA.md`](INVENTORY_SCHEMA.md)); `PlanTools` in `go/kp-inventory` is the pure mapping.
CLI wiring and mission orchestration are tracked separately (#236).

## Scanner subprocess kernel (`ToolExec`)

Untrusted repositories run through `defaultToolExec` in `go/kpadapter/exec.go` (injectable as `ToolExec` in
tests). Adapters call `toolExecOrDefault` so production runs pick up the hardened path automatically.

### Exit codes and failures

| Outcome | Adapter `coverage` | Notes |
| --- | --- | --- |
| Exit `0` or `1` with parseable JSON | Usually `completed` | `1` often means “findings present” for scanners that use that convention. |
| Exit `≥ 2` or **negative** (signal death) | `failed` | `scannerFailedExit` treats `code < 0` and `code ≥ 2` as tool failure. |
| Context deadline / cancel | `failed` | `defaultToolExec` returns `ctx.Err()` (not exit `-1` with a nil error). |
| JSON decode error | `failed` | Same as today. |
| Stdout/stderr over cap | `failed` | Exit `2` and `output_limit_exceeded` error (see below). |

`zizmor` uses `zizmorToolFailed` (`code < 0` or `code != 0`) because `--no-exit-codes` is set; signal death
still maps to `failed`.

### Timeouts and process groups

Each adapter run should pass a bounded `context.Context` (see `DefaultAdapterTimeout`). On cancel or
deadline, `defaultToolExec` sets `cmd.WaitDelay` (2s) and, on **Unix**, puts the scanner in its own
process group (`Setpgid`) and kills the group (`SIGKILL` to `-pgid`) so grandchildren cannot keep pipes
open after the parent dies. On **Windows**, only the direct child is killed (no job object); grandchildren
may survive — **not verified** on Windows CI in this repo.

### Environment allowlist

Child environments are **deny-by-default**. Only `PATH`, `HOME`, `TMPDIR`, `TZ`, `LANG`, and `LC_*` are
copied from the parent. Secrets, Git metadata, and proxy/CA variables are **not** passed unless an adapter
adds them via explicit `name=value` pairs merged into `scrubbedEnv` (for example semgrep sets
`SEMGREP_SEND_METRICS=off`, `SEMGREP_VERSION_CHECK=0`, and clears `SEMGREP_APP_TOKEN`). This prevents hook
exported `GIT_DIR` / `GIT_INDEX_FILE` from redirecting a scan at the wrong repository.

Network egress from a scan therefore requires an adapter to opt in (for example by adding `HTTPS_PROXY` to
its extra env); the kernel does not pass proxy variables by default.

### Output caps

Stdout is capped at **64 MiB** and stderr at **1 MiB** (`maxToolStdoutBytes` / `maxToolStderrBytes`, overridable
in tests). Exceeding a cap kills the process group and surfaces `output_limit_exceeded`.

### Tool version probes

`toolVersion` runs `--version` (or tool-specific argv) in a fresh empty temp directory (never the scanned repo
or KP’s working directory), strips ANSI and non-ASCII bytes, trims, caps at `kpreceipt.MaxLenToolVersion`, and
records `unknown` when nothing usable remains.

## Coverage semantics

Receipt `tools[].coverage` uses five states (ADR-0013). The adapter runner in `go/kpadapter/runner.go`
applies these rules per planned tool row:

| Coverage | Meaning | Findings |
| --- | --- | --- |
| `not_applicable` | Inventory produced **no** `signal_ids` for this adapter (or adapter-specific scope missing, e.g. no `.github/workflows` for zizmor). **No subprocess.** | Must be zero. |
| `not_installed` | Row was applicable but the host binary was not resolved on PATH (`ToolResolver`). **Adapter `Run` is not called.** | Must be zero. |
| `completed` | Binary ran to a successful parse; exit code may be non-zero when the tool signals findings (e.g. gitleaks exit 1). | Zero or more `suspected` findings. |
| `failed` | Spawn error, context timeout/cancel, signal death (negative exit), exit `≥ 2`, output cap exceeded, tool-specific failure with no parseable findings, or JSON decode error. | **Must be zero** (validator enforces). |
| `not_configured` | Semgrep has no operator rules bundle (`MANIFEST.sha256` missing on the default target `rules/` path). The process exits **5** when this is the only gap. Finish coverage with `kp-code-security --offline-bundle`. Target-repo rules are not an equivalent path. | **Must be zero**. |
| `skipped` | Reserved for operator/HITL skips (not set by current adapters). | — |

Each `tools[]` row copies `signal_ids` from the inventory plan so the receipt records which facts
motivated the adapter.

## Signal → adapter map

Mapping is implemented in `go/kp-inventory/plan.go` (`adapterSignalIDs`). Host allowlist names are in
`AllHostToolNames` / `schemas/kp-inventory.v1.schema.json`.

| Adapter | Inventory signals (when row is applicable) | Notes |
| --- | --- | --- |
| `antq` | `lang.clojure` (+ dotted variants) | Outdated-deps signal; JSON reporter. |
| `bandit` | `lang.python` | |
| `gitleaks` | Always planned. All non-`boundary` signals, or `tree.files` when there is none | A release without the `git` subcommand or without `--report-path -` on stdout is not run (`not_run`), because it would write a file named `-` into the target. `git .` JSON may include `Commit`. A full hex commit is stored with `exists_at_head` (path exists at the scanned HEAD via `kpgit`). It reads commits only: a secret in an untracked, modified, or staged file is not seen until it is committed ([known limits](CODE_SECURITY_KNOWN_LIMITS.md), item 13). **`history only` does not mean the secret is safe:** a secret removed from HEAD stays in git history and must be rotated. The flag only records whether that path exists at HEAD. |
| `gosec` | `lang.go` | |
| `govulncheck` | `lang.go` | Reachability; JSON stream (`finding` records). |
| `hadolint` | `iac.dockerfile` | Finds Dockerfiles under target. |
| `kics` | Any `category: iac` signal | Writes `results.json` under a temp output dir. |
| `osv-scanner` | `lockfile.*` and/or `manifest.*` fallback | |
| `ruff` | `lang.python` | |
| `semgrep` | Always planned. All non-`boundary` signals, or `tree.files` when there is none | Operator bundle via `--offline-bundle`; `MANIFEST.sha256` is verified (#232). A missing bundle on an external repo is `not_configured`, not `failed`. |
| `shellcheck` | `lang.shell` | |
| `trivy` | Any `category: iac` signal | **`trivy config` only** (misconfiguration). |
| `grype` | `lockfile.*` and/or `manifest.*` | Filesystem SCA of the target directory. `GRYPE_DB_AUTO_UPDATE=false`. |
| `oscap` | `host.posture` only when `KP_HOST_POSTURE=1` | Audits the host that runs KP, not the repository. Missing profile or SCAP content is `not_configured`. |
| `lynis` | `host.posture` only when `KP_HOST_POSTURE=1` | Audits the host that runs KP. A report without `hardening_index=` is `failed`. |
| `zizmor` | `ci.github_actions` | Requires `.github/workflows` on disk. |

## Stub-only verification (honest limit)

As of slice B6 (2026-09-26), **unit tests exercise adapters with injected `ToolExec` stubs and checked-in
JSON fixtures** — not live scanner binaries on CI. On the executor host at slice time:

| Adapter | Live binary exercised in this slice | Notes |
| --- | --- | --- |
| `govulncheck` | **Partial** [V] | JSON stream shape spot-checked locally; adapter tests use fixtures only. |
| `gosec` | **No** | Not on PATH; stub-only. |
| `hadolint` | **No** | Not on PATH; stub-only. |
| `kics` | **No** | Not on PATH; stub-only. |
| `trivy` | **No** | Not on PATH; stub-only. |
| `grype` | **No** | Fixture JSON only. |
| `oscap` | **No** | Text report fixture only. |
| `lynis` | **No** | Report fixture only. |
| `antq` | **No** | Not on PATH; stub-only. |

Earlier slices (semgrep, gitleaks, osv-scanner, linters, zizmor) follow the same stub-first pattern;
end-to-end receipt missions remain #236.

## Related

- Inventory contract: [INVENTORY_SCHEMA.md](INVENTORY_SCHEMA.md)
- Receipt contract: [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)
- Mission ADR: [ADR-0013](adr/ADR-0013-code-security-mission-design.md)
