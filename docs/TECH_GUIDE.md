# Technical guide (Keen Platypus)

**Português (Brasil):** [TECH_GUIDE.pt_BR.md](TECH_GUIDE.pt_BR.md)

Requirements, install of **KP itself**, harness configuration, and where code lives. Operator
walkthrough of commands: [USAGE.md](USAGE.md) · [USAGE.pt_BR.md](USAGE.pt_BR.md). Symptom → check:
[TROUBLESHOOTING.md](TROUBLESHOOTING.md). Install/run of the tool (not the scan target):
[deploy/DEPLOY.md](deploy/DEPLOY.md).

Human toolchain notes for **zero**, Ollama, nmap, Signal, … remain in [`SETUP.md`](../SETUP.md)
(*pair pending*). This file does not duplicate that cookbook.

---

## 1. What KP is (and is not)

- **Is:** a polyglot CLI + optional TUI. Deterministic stages are Go / FPC / Rust;

  Python only **dispatches** natives ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)).

- **Is not:** a REST API, Docker Compose stack, Kubernetes workload, or findings-sink database

  (those Data Boar deploy chapters do not apply).

Architecture: [ADR-0004](adr/ADR-0004-mission-domain-and-substrate.md),
[ADR-0005](adr/ADR-0005-mechanical-vs-judgment-pipeline.md),
[ADR-0006](adr/ADR-0006-validation-agent-stage-4-5.md).

---

## 2. Requirements

### 2.1 Always needed to *run* a recon mission

| Dependency                                | Why                                                           |
| ----------                                | ---                                                           |
| Python **≥ 3.9** + **pipx**               | Thin entry (`pywrap/`)                                        |
| Compiled natives for the tools you invoke | Go/FPC/Rust outputs the shim locates                          |
| `nmap`                                    | Stage 1 (`kp-recon`)                                          |
| GNU `timeout`                             | Stage 1 bounds nmap (Linux/macOS; Windows: see platform note) |
| `bin/kp-redact` (Go; Python shim)         | Fail-closed filter on mechanical capture                      |
| Network authorization for **one** host    | Product rule, not a package                                   |

Stage 2 (`kp-vuln-scan`, Go) additionally expects some of: `whatweb`, `curl`, `nikto`, optional
`testssl.sh` / `sslyze` / `tshark`. Missing optional tools **warn and skip**.

Stage 3 (`kp-cve-lookup`, Go): HTTPS to NVD CVE/CPE 2.0 (`encoding/json`, no `jq`). Optional
`NVD_API_KEY` as header `apiKey`. Stage publish: `pandoc`, `gh` if commenting.

Judgment / Layer A: a **harness** (default `zero`) plus a local or BYO LLM. KP does not
hardcode `zero exec` in FPC/Go — see §5.

### 2.2 Toolchains to *build* natives (developers / CI)

| Language                | Components                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| --------                | ----------                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Go                      | `go/kp-recon` (nmap + RDAP HTTPS via stdlib), `go/kp-layer-c`, `go/kp-redact` (RE2), `go/kp-cred-check`, `go/kp-publish`, `go/kp-vuln-scan`, `go/kp-template-scan`, `go/kp-cve-lookup` (NVD HTTP+JSON, `CGO_ENABLED=0`), `go/kp-stage4` (CVE-id join into `kp-finding.v1`), `go/kp-license-check` (embedded trust anchor; key override only with `-tags licensetest`), `go/kpreceipt` / `kp-receipt-validate`, `go/kp-inventory`, `go/kp-baseline` (baseline/suppressions in the target repo), `go/kp-code-security` (pre-PR run + reports), `go/kpreport`, `go/kppolicy`, `go/kpscan` (shared target/TLS helpers), `tui/` |
| FPC 3.2.x               | `fpc/kp-health`, `kp-harness-setup`, `zero-review`, `kp-layer-a`, `kp-stage45`, `kp-passive-recon`, `kp-deep-test`, `kp-sage-triage`, `kp-lynx-query`, `kp-review`, `kp-review-phased` (also `kp-issue-triage`, `kp-validate-phased` argv modes), `kp-recon-export`, `kp-recon-export-audience`, `kp-code-review`, `kp-code-review-pr-comment`, `kp-validate`                                                                                                                                                                                                                                                              |
| Rust                    | `rust/kp-notify-webhook`, `rust/kp-notify-signal`, `rust/kp-otel` (HTTPS: rustls; static: musl target)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| Python                  | `pywrap/` only                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| Go (harness ACP helper) | `go/kp-acp/` — JSON-line ACP session used when `KP_HARNESS_TRANSPORT=acp`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  |

One-shot from repo root: `./scripts/build-native-bins.sh`. The script finishes by writing
`bin/.kp-build-stamp`: stamp **v1** is `commit` + `dirty`; **v2** adds `binaries[]` with
`name`, repo-relative `path`, `sha256`, and `sources` (Go → entire `go/` tree; FPC →
`fpc/<dir>` + `fpc/common`; Rust → `rust/<crate>`; `kp-tui` → `tui` + `go/`). `kp-health`
and the `bin/kp-*` dispatcher use v2 for per-binary staleness (path-scoped `git diff`, sha256
check); v1 stamps still get the coarse HEAD mismatch warning only. The same script
embeds that commit: Go `-ldflags -X`, FPC `kpbuildstamp.inc` with `-dKP_BUILD_STAMP`,
Rust `KP_BUILD_COMMIT` / `KP_BUILD_DIRTY`. A bare `--version` prints
`kp-build <commit> dirty=<true|false>`. A build that did not run the script prints
`kp-build unknown dirty=unknown`. Rust stamps `KP_BUILD_COMMIT` only when the value is 7–64 lowercase hex digits; anything else, including a newline, becomes `unknown`. Opt out of dispatcher stderr: `KP_NO_STALE_WARN=1`. Fix: rerun the build script. The
sidecar is gitignored; CI jobs that only compile Go are unaffected when they skip the full
native build. Operator wrapper: `./scripts/build-operator-native.sh` (same stamp).

**Adding a new Go `bin/kp-*` native:** create `go/<module>/` (+ `cmd/<name>/` if needed), append the
module to `scripts/build-native-bins.sh` and `scripts/cross-compile-kp.sh`, `scripts/lib/kp_sbom_cdx.py`,
`pywrap/src/keen_platypus/dispatch.py` and `pywrap/pyproject.toml`, add `bin/kp-*` shim,
`scripts/lib/kp_cli_surface.py` (then regenerate man/completion), and list
`go/<module>/<binary>[.exe]` in `.gitignore`.

CI also cross-compiles evidence targets; see
`docs/plans/PLAN_KP_RETIRE_BASH_CROSSPLATFORM.md` ([plans index](README.md#plans-and-pmo-english-only)).

---

## 3. Install KP

Preferred operator path: [deploy/DEPLOY.md](deploy/DEPLOY.md) (`pipx install ./pywrap` after
natives exist). Checkout path: `PYTHONPATH=pywrap/src` or the committed `bin/` Python shims.

`kp-health --install-missing` and `kp-harness-setup --install-deps` can install **missing host
deps** (Ollama, zero, …) via **native managers**. Logic is **FPC** (`fpc/common/kpinstall.pas`),
not Python. The harness is `KP_HARNESS_CMD` (default `zero`); only `zero` has an installer, so for
any other missing harness both commands name it and install nothing (keen-platypus#469).

| Rule            | Behaviour                                                                                                                                                                                        |                                                          |
| ----            | ---------                                                                                                                                                                                        |                                                          |
| Confirmation    | TTY: prompt `[s/N]`. Non-TTY / CI: **refuse** with instructions unless `--yes` or `KP_INSTALL_CONFIRM=1`. `--dry-run` prints only.                                                               |                                                          |
| Privilege       | **User-local first** on every OS (`~/.local/bin`, pipx/npm prefix, `cargo --root`, `winget --scope user`, user Homebrew). Privileged apt/dnf/pacman/choco only if there is no unprivileged path. |                                                          |
| Unknown manager | Loud fail + point at `SETUP.md`. No `curl \                                                                                                                                                      | sh`. Scripts are downloaded to a file and run with args. |

---

## 4. Layout of the tree

```text
pywrap/                 pipx package (dispatch only)
bin/kp-*                Python shims (TUI: run tui/kp-tui after build — no bin/kp-tui)
go/                     kp-recon, kp-layer-c, kp-redact, kp-cred-check, kp-publish, kp-vuln-scan, kp-template-scan, kp-cve-lookup, kp-stage4, kp-license-check, kpscan, kp-acp
tui/                    kp-tui binary (tui/kp-tui)
fpc/                    health, harness-setup, zero-review, layer-a, stage45, passive-recon, deep-test, sage-triage, lynx-query, review, review-phased, export, code-review, validate
rust/                   kp-notify-webhook, kp-notify-signal, kp-otel
skills/                 security-recon, code-review (English; harness-loaded)
AGENTS.md               always-on agent rules (English)
scripts/*.sh            developer/CI only — not the app execution path
```

Payloads for a future wheel: `keen_platypus/payloads/<os>-<arch>/`.

---

## 5. Harness-agnostic configuration

[AGENTS.md](../AGENTS.md): KP owns mission and evidence; the **harness** owns session and model.
Phased review, Layer A, TUI judges, and `kp-review` call the harness — preferably over **ACP**
([ADR-0012](adr/ADR-0012-model-access-harness-acp.md) Accepted). There is no supported direct
HTTP client to Ollama/OpenAI from KP mission code (`tests/bats/kp_no_direct_llm_http.bats`).

| Variable                                                           | Default                     | Role                                                                                                                                                                                                                                                                         |
| --------                                                           | -------                     | ----                                                                                                                                                                                                                                                                         |
| `KP_HARNESS_CMD`                                                   | `zero`                      | Harness binary                                                                                                                                                                                                                                                               |
| `KP_HARNESS_EXEC_SUBCOMMAND`                                       | `exec`                      | Subcommand when `KP_HARNESS_TRANSPORT=exec`                                                                                                                                                                                                                                  |
| `KP_HARNESS_TRANSPORT`                                             | `acp`                       | `acp` (JSON-line session via `go/kp-acp/`) or `exec` (`zero exec …`) — invalid values fail closed                                                                                                                                                                            |
| `KP_HARNESS_ACP_CMD`                                               | (empty)                     | If set, full argv for the ACP agent (overrides split below)                                                                                                                                                                                                                  |
| `KP_ZERO_ACP_BIN` / `KP_HARNESS_CMD` + `KP_HARNESS_ACP_SUBCOMMAND` | `zero` + `acp`              | Agent binary and subcommand when `KP_HARNESS_ACP_CMD` unset                                                                                                                                                                                                                  |
| `KP_REVIEW_LADDER_PROFILES`                                        | (empty)                     | Comma-separated harness profiles for `--provider ladder`; empty = active profile only                                                                                                                                                                                        |
| `KP_REVIEW_LADDER_ALLOW_EXTERNAL`                                  | off                         | Must be truthy (or use CLI `--allow-external-tier`) before external `baseUrl` profiles run                                                                                                                                                                                   |
| `KP_LAYER_A_HARNESS_EXTRA_ARGS`                                    | (empty)                     | Opaque extra argv for Layer A, space-separated. Appended to `Extra` after `-f`/`-m`, not parsed. The active harness interprets the tokens.                                                                                                                                   |
| `ZERO_RESPONSE_HEADER_TIMEOUT`                                     | `900s` on the phased ladder | Header wait exported to the harness child on exec and ACP. An operator value is kept. Provisional until a measured distribution; the intended band is 270–300s (keen-platypus#386). `kp-review` is the phased ladder; the single-prompt path is retired (keen-platypus#390). |
| `ZERO_STREAM_IDLE_TIMEOUT`                                         | `900s` on the phased ladder | Idle wait between stream chunks, same export rule as the header timeout.                                                                                                                                                                                                     |

Assembler: `fpc/common/kpharnessinvoke.pas` and `fpc/common/kpharnessacp.pas` (Layer A /
`kp-stage45`, phased matrix). A future harness swap should not require editing every script.

### `zero` version and fork patches

- **Supported minimum:** `0.13.0`, rule in `fpc/common/kpversion.pas` (shared by kp-doctor and
  kp-health). Build metadata after `+` does
  not affect precedence (`0.13.0+up.9...databoar...` meets the minimum); a pre-release
  (`0.13.0-rc1`) is rejected.
- **Recommended:** `>= 0.14.0` (operator decision, 2026-11-27). Reference release: `v0.14.0` from
  `Twigpine/zero`; artifact `zero-v0.14.0-linux-x64.tar.gz`, sha256
  `978ef4cd3aea807cb28f98067b6971e130f53b074caa83c9d8509c26684d9573`
  (checked with `gh release view v0.14.0 --repo Twigpine/zero`). KP never downgrades a newer
  installed version.
- **Origin:** public upstream `Twigpine/zero`. A local build may be ahead of the public release —
  on 2026-11-27 the development host ran
  `0.14.0+up.0.8d23195f.databoar.bf0010f0.rmodel.sbxcompanion.acphard.ustats`. The suffix marks
  fork patches, not a published version.

Pure upstream `v0.14.0` **does not carry** the patches below. What KP loses without them, read
from KP code and the fork reference (`build/patch-labels.tsv` and `docs/upstream/*.md` in
`FabioLeitao/zero`):

| Patch | What it does | What KP loses without it | Upstream status on 2026-11-27 |
| --- | --- | --- | --- |
| `rmodel` | Records the provider-reported `resolvedModel` on usage events (`internal/usage`, `internal/zeroruntime`). | `ReadSessionUsage` (`fpc/common/kpphasedusage.pas`) and the report's `model_source` (`fpc/common/kpphasedreport.pas`) no longer identify the model that answered: the source falls back to proxy/alias. This affects fixed-model audit and `auto` profiles (5.5). | [#1148](https://github.com/Twigpine/zero/issues/1148) open, no PR. |
| `acphard` | Bounds ACP frame size and concurrent request goroutines. | The phased ladder uses ACP by default; without it the client has no such bound. | PR [#944](https://github.com/Twigpine/zero/pull/944) open, not merged (issue #923). |
| `sbxcompanion` | `make build` also builds `zero-linux-sandbox` on Linux and `make clean` removes it. | Nothing for release installs: `zero-linux-sandbox` ships in the public artifact. It only affects source builds. | No PR; draft Discussion in the fork. |
| `ustats` | Activity summary at the end of `zero usage report` (sessions, prompts, steps, tool results, active days, streak, heatmap). | The summary is absent: the `v0.13.0` and `v0.14.0` help output ends at the cost estimate. | No upstream trail; label present in the fork's `build/patch-labels.tsv`. |

Already in the public release, so **not** losses: degraded sandbox (#1082, in v0.14.0), header
timeout (#1106), ACP token usage (#1137), and `workspaceindex` honoring `.gitignore`. The fork's
`docs/upstream/inventario.md` is the dated reference for these states.

### Nested `kp-*` binaries (`RunKpBin`)

FPC orchestrators resolve allowlisted helpers via `RunKpBin` in `fpc/common/kpcommon.pas`
(`ResolveKpBinPath`). Order: optional per-tool override env (absolute path only), then
`KP_BIN`/`bin/`, then the repo native (`go/kp-recon/kp-recon`, `fpc/kp-code-review/kp_code_review`,
…), then `PATH`. A relative override is rejected. **`KP_RECON_BIN`** overrides `kp-recon` for
`kp-validate` and full-target `kp-validate-phased` (not the `--finding` one-line mode, which skips
recon). Hermetic tests set `KP_RECON_BIN` to a stub; they do not rely on prepending a fake
`kp-recon` to `PATH`. **`KP_CODE_REVIEW_BIN`** overrides `kp-code-review` for `kp-review`,
`kp-review-phased`, and `kp-issue-triage` (Stage 1 deterministic scan). Unset uses the repo
native under `fpc/kp-code-review/kp_code_review` (not a same-named shim on `PATH`). Hermetic
tests set `KP_CODE_REVIEW_BIN` to a stub under `tests/fixtures/bin-stubs/`.

## Scenario — force exec transport for one Layer A dry-run:

```bash
KP_HARNESS_TRANSPORT=exec kp-layer-a --from-layer-c layer-c.json --dry-run
```

## Scenario — phased PR review with ladder (needs `gh` auth):

```bash
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder
# External cloud tier additionally requires --allow-external-tier or KP_REVIEW_LADDER_ALLOW_EXTERNAL=1
```

**Skills** on the phased ladder (`kp-review-phased`, `kp-issue-triage`, `kp-validate-phased`) are
the body of `skills/<name>/SKILL.md`, embedded after the `/<skill>` line. ACP and exec do not
expand that slash command. No flag or environment variable turns the embed off. A matrix row without `skill` is rejected when the matrix is read. A missing, empty,
unsafe, or oversized skill fails the run closed and does not write a report that looks valid. A
successful call records `skill_loaded` (keen-platypus#389). The phased default stays ACP. `zero acp` accepts no flags, so `--enabled-tools`, `--exec-profile`, `--tag`, `--session-title`, `--no-completion-gate`, and `-o stream-json` are passed only when `KP_HARNESS_TRANSPORT=exec`. That exec argv exposes `read_file,grep,glob,skill` and does not pass `--allow-escalation`. `kp-health` and `kp-doctor` fail when `zero exec --plan --list-tools` does not name `skill`; `kp-doctor` runs that probe only when `KP_HARNESS_CMD` is `zero` (keen-platypus#467). A measured `zero context` still counts 16 tools and 3806 tool tokens on ACP; this slice does not claim a token saving. The default `pr` and `base` matrices load `review-candidates`, `review-validate`, `review-refute`, and `review-second-opinion`: short stage rubrics that forbid tools and pin the answer line. `second_opinion` runs only after a CONFIRMED HIGH or CRITICAL claim, on a different model family from `templates/kp-review-phased/model-families.json`. An unknown family, or no other family, turns that verdict UNVERIFIABLE and names the reason. An external family is used only with `--allow-external-tier` or `KP_REVIEW_LADDER_ALLOW_EXTERNAL`; without that consent the diff stays local. The interactive `code-review` skill stays for an agent that runs the wrapper. After editing `skills/*/SKILL.md`, run
`kp-harness-setup` so the harness copy under the user store does not hash-mismatch (`kp-health`
skill check).

Verify a skill actually loaded (skill-specific text in the transcript). Command line flags are
not proof (#102).

---

## 6. Platform maturity

Language **toolchain** support for Linux / macOS / Windows / FreeBSD / Solaris is documented by
upstream Go and FPC (issue #76). That is **not** the same as KP having been **executed** on every
OS.

| Platform                                 | KP posture                                                                                                          |
| --------                                 | ----------                                                                                                          |
| Linux (CI `ubuntu-latest`, operator lab) | **Tested** (host-run smoke, bats, recon wrappers)                                                                   |
| macOS (CI `macos-15`)                    | **Tested** (host-run smoke)                                                                                         |
| Windows (CI `windows-latest`)            | **Tested** (host-run smoke). Recon tools (`nmap`, `timeout`) may still need a Unix-like environment; see `SETUP.md` |
| FreeBSD, Solaris                         | **Toolchain / cross-compile + `file(1)`** in this slice. **Runtime behaviour not verified** on those hosts          |

Rust `kp-notify-webhook`: official Windows/macOS/FreeBSD targets; Solaris/illumos is weaker
upstream — do not assume a static musl-class build there without checking.

Windows PE, Linux ELF, macOS Mach-O (and FreeBSD/Solaris when tagged) are how the **Python
dispatcher** picks a payload. CI execution smoke is Ubuntu + Windows + macOS 14 only.

---

## 7. Why HTTPS notify is Rust, not FPC

FPC `opensslsockets` is `dlopen`-based. Full static link (`-Xt`) fails with
`undefined reference to '_DYNAMIC'`. That is why **`kp-notify-webhook` is Rust** (rustls), not
FPC ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md) item 3). Local-only FPC
tools still **dynamic-link** (`TProcess`/sockets hit the same static-PIE class). Details:
[`fpc/README.md`](../fpc/README.md).

---

## 8. Quality gate

From repo root: `./scripts/check-all.sh` (full CI mirror) or `--fast` (shellcheck + bats +
gitleaks + rewrite crate tests). Hooks: `./scripts/install-hooks.sh`.
