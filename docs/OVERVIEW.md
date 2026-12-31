# Keen Platypus — DevSecOps sidecar

**Português (Brasil):** [README.pt_BR.md](README.pt_BR.md)

> **Name locked (2026-09-08).** Repository: `DataBoar/keen-platypus`.

Data Boar ecosystem sidecar: **local or hosted** models through the harness **BYO-LLM** contract
([`zero`](https://github.com/gitlawb/zero) recommended today) — **no vendor lock-in**. Third
“bestiary friend” after the DPO and SRE companions ([[carrion-crow]]) — the **DevSecOps friend**:
authorized recon, PR review, phase-1 pentest correlation (`kp-striker`), audience-specific exports (dev, PMO, CISO).

Human docs follow **[ADR-0011](docs/adr/ADR-0011-documentation-policy-bilingual.md)** (Proposed):
English canonical plus `*.pt_BR.md` mirrors where pairs exist. Runtime agent files (`AGENTS.md`,
`skills/*/SKILL.md`) stay English-only per [ADR-0007](docs/adr/ADR-0007-runtime-docs-english-only.md).

## v0.1 scope

> **DevSecOps sidecar, BYO-LLM / harness-agnostic**

Version 0.10.1 covers two jobs: **recon** of one authorized target and **code review**. Deep-test is
opt-in, through a Strix you install yourself (`kp-deep-test`). KP brings no model, no harness and no
external scanner: you choose and install them.

- **Runs on:** Linux x86_64 with glibc 2.34 or newer, or FreeBSD 15 amd64; Python 3.9 or newer.
  Windows only through WSL2.
- **Install:** PyPI, deb, rpm, Arch, Void glibc or FreeBSD pkg. Steps per channel in
  [SETUP.md](SETUP.md#install-keen-platypus-0101).
- **Not in 0.10.1:** native Windows, macOS, Alpine and Void musl packages, and `kp-striker` as an
  installed command. The mission table below describes the source tree, which is wider than the package.
- **Is not:** a substitute for a human pentest or reviewer, or permission to scan a target.

What it does, the roadmap and the limits: [CHANGELOG.md](CHANGELOG.md).

## Identity and origin

> *“Our first step toward our own strix+metatron+greptile (Data Boar sidecar plugin, with LLM
> too…)”* — operator, 2026-09-03. Full note:
> `devsecops-amiga-local-reviewer-NEW-bestial-idea_2026-09-03.pt_BR.md`.

## Architecture — missions by color, harness over ACP

Four-criteria heuristic (Herding Vicuna — `herding-vicuna-SOUL-and-doctrine.pt_BR.md`): the
missions share one output pipeline (finding → correlation → validation → GRC report), routed via
🐫 **Herding Vicuna** (broker SEED, subordinado ao Maestro). The table below is the source of
truth; other docs link here.

| Mission                           | Typical entry                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             | Status                                                                                                                                                        |
| ---                               | ---                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                       | ---                                                                                                                                                           |
| **blue-team** (recon + vuln scan) | Inspired by Metatron and other similar tools - Skill [`security-recon`](skills/security-recon/SKILL.md); [`kp-health`](bin/kp-health) `--target` (Stage 0 gate); [`kp-recon`](bin/kp-recon) … [`kp-vuln-scan`](bin/kp-vuln-scan); [`kp-cve-lookup`](bin/kp-cve-lookup); TUI stages 1–6 | **in use.** Mechanical stages + LLM correlation |
| **blue-team** (code & supply chain) | [`kp-code-security`](bin/kp-code-security) (gitleaks, semgrep, osv-scanner, grype, bandit, shellcheck, zizmor, ruff — config read from the trusted base), [`kp-config-guard`](bin/kp-config-guard), [`kp-template-scan`](bin/kp-template-scan), [`kp-license-check`](bin/kp-license-check) | **in use**; trivy/hadolint/kics in keen-platypus#420 (dev repo issues #420) |
| **orange-team** (code review) | Inspired by Greptile and other similar tools - Deterministic [`kp-code-review`](bin/kp-code-review); **tier-0 CLJ** [`kp-review-clj-tier0`](bin/kp-review-clj-tier0) before harness escalation; phased matrix [`kp-review-phased`](bin/kp-review-phased), [`kp-issue-triage`](bin/kp-issue-triage), [`kp-validate-phased`](bin/kp-validate-phased); skill [`code-review`](skills/code-review/SKILL.md); **Stage 4.5** ([ADR-0006](docs/adr/ADR-0006-validation-agent-stage-4-5.md): Layer C `go/kp-layer-c`, Layer A `fpc/kp-layer-a`, `bin/kp-stage45`) | **in use.** Tier-0 can close with zero LLM calls; LLM paths use harness/ACP only ([ADR-0012](docs/adr/ADR-0012-model-access-harness-acp.md) Accepted) — no Go HTTP ladder |
| **red-team** (pentest) | Inspired by Strix and other similar tools - Stage 5: [`kp-striker`](go/kp-striker) — native phase 1 (recon and correlation on one authorized target). No Strix, Docker, or Caido | **phase 1 only.** Live attack confirmation, CLJ passage between stages, and a two-model comparison stay open |
| **white-team** (governance & GRC) | Consent and authorization (`--confirm-escalate`, egress consent), receipts ([`kp-receipt-validate`](bin/kp-receipt-validate)), redaction ([`kp-redact`](bin/kp-redact)), audience exports ([`kp-publish`](bin/kp-publish), [`kp-recon-export-audience`](bin/kp-recon-export-audience)); SARIF → Lynx → Tortoise → GRC report via **scribe-panda** (`docs/plans/PLAN_KP_SHARED_FINDINGS_SARIF_GRC.md`) | receipts/consent/redaction **in use**; SARIF → GRC via scribe-panda **planned** |
| **purple-team** (red ↔ blue loop) | Red findings from `kp-striker` replayed against what the blue path observed and reported, to show which attacks the blue side would and would not catch | **Partial:** blue → red in use (`kp-striker --sast`/`--dast`); red → blue not built (keen-platypus#423 (dev repo issues #423), builds on keen-platypus#321 (dev repo issues #321) and keen-platypus#320 (dev repo issues #320)) |

Color words: [docs/SOUL.md](docs/SOUL.md) (§ "O pipeline") and [ADR-0009](docs/adr/ADR-0009-mission-color-taxonomy.md).

**Harness:** [`zero`](https://github.com/gitlawb/zero) is the **current recommendation** (real
evidence and tests), but KP does **not** hard-code it — any runner that satisfies session/model/capability
contract works (`KP_HARNESS_CMD`, `fpc/common/kpharnessinvoke.pas`). **LLM calls** in phased review,
triage, validation, and TUI judges go through that harness, preferably over **ACP** (`go/kp-acp/`,
`KP_HARNESS_TRANSPORT=acp|exec`, `KP_HARNESS_ACP_*`) — not ad-hoc HTTP to model endpoints; the old
Go HTTP ladder under `go/kpreview/` was removed. See [ADR-0004](docs/adr/ADR-0004-mission-domain-and-substrate.md)
and [ADR-0012](docs/adr/ADR-0012-model-access-harness-acp.md).

PentestGPT / PentAGI stay **outside** these missions (research issue #2); neither is default.

**Architecture decisions:** full index [`docs/adr/README.md`](docs/adr/README.md) (ADR-0000 through
ADR-0016 on this branch; 0016 Proposed until operator acceptance).

## Primary entry — TUI

Main interface today: **`kp-tui`** (Go + Bubble Tea, `tui/`): pick mission (`security-recon` /
`code-review`), navigate stages 1–6. Documented Stage 5 is `kp-striker` (phase 1). Flow, flags, CLI:
[`docs/USAGE.md`](docs/USAGE.md).

Packaged install: [SETUP.md](SETUP.md#install-keen-platypus-0101). From source: **`pipx install ./pywrap`** (console scripts) or checkout + `bin/kp-*` Python shims — see
[`docs/deploy/DEPLOY.md`](docs/deploy/DEPLOY.md) and USAGE §1.

## Optional layers (Stage 5 / consent)

- **`kp-sage-triage`**, **`kp-lynx-query`** — optional Stage 5 triage / retrieval (embedded fallback when

  unavailable). Quati → redact → Lynx → KP pipe: [`docs/PIPE.md`](docs/PIPE.md) · [PIPE.pt_BR.md](docs/PIPE.pt_BR.md).

- **ACP client** (`tui/`, issue #164) — human consent for permission elevation (network/exec) when the

  harness needs it; generic infra, not tied to one stage.

- **`kp-license-check`** — verifies Data Boar license/grant JWTs (`go/kp-license-check/`); Remora tier-0

  pre-flight calls `-require-grant keen-platypus` before CLJ runs (`docs/plans/PLAN_KP_LICENSE_CHECK.md`; plan index:
  [docs/README.md](docs/README.md#plans-and-pmo-english-only)).

## What already exists (quick map)

Deterministic wrappers and exports (`kp-recon-export`, `kp-recon-export-audience`, `kp-cve-lookup`,
`kp-redact`, `kp-code-review`, `kp-code-review-pr-comment`, passive recon, notifications, license check,
phased review tools, etc.), skills under `skills/`, hermetic tests under `tests/`. **Orchestration:** every
`bin/kp-*` entry is a **Python shim** to native Go/Rust/FPC binaries ([ADR-0008](docs/adr/ADR-0008-polyglot-orchestration-rust-opt-in.md),
`docs/plans/PLAN_KP_MULTILANG_REWRITE.md`) — rewrite **in progress**, not 100% complete.

**Substrate vs target health:** `kp-health` with no target checks **your** machine (harness, skills, Ollama
substrate); `kp-health --target <host>` is the cheap pre-scan gate before heavy recon (skill Stage 0).

**CI / security:** workflow [`security.yml`](.github/workflows/security.yml) (shellcheck, semgrep, zizmor,
gitleaks, osv-scanner, bats, …) — local mirror: `./scripts/check-all.sh` (includes the case-insensitive filename-collision guard).

## Documentation map

Detail lives in linked guides — not duplicated here. Index: **[`docs/README.md`](docs/README.md)** ·
**[`docs/README.pt_BR.md`](docs/README.pt_BR.md)**.

| Topic                  | English                                            | Português (pt-BR)                                              |
| ---                    | ---                                                | ---                                                            |
| Documentation index    | [docs/README.md](docs/README.md)                   | [docs/README.pt_BR.md](docs/README.pt_BR.md)                   |
| CLI, TUI, stages       | [docs/USAGE.md](docs/USAGE.md)                     | [docs/USAGE.pt_BR.md](docs/USAGE.pt_BR.md)                     |
| Quati → Lynx → KP pipe | [docs/PIPE.md](docs/PIPE.md)                       | [docs/PIPE.pt_BR.md](docs/PIPE.pt_BR.md)                       |
| Issue types and labels | [docs/ISSUE_TAXONOMY.md](docs/ISSUE_TAXONOMY.md)   | [docs/ISSUE_TAXONOMY.pt_BR.md](docs/ISSUE_TAXONOMY.pt_BR.md)   |
| Assurance / OWASP map  | [docs/ASSURANCE_CASE.md](docs/ASSURANCE_CASE.md)   | *pair pending*                                                 |
| Toolchain and layout   | [docs/TECH_GUIDE.md](docs/TECH_GUIDE.md)           | [docs/TECH_GUIDE.pt_BR.md](docs/TECH_GUIDE.pt_BR.md)           |
| Troubleshooting        | [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) | [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md) |
| Deploy / pipx          | [docs/deploy/DEPLOY.md](docs/deploy/DEPLOY.md)     | *pair pending*                                                 |
| Copy-paste mission     | [QUICKSTART.md](QUICKSTART.md)                     | *pair pending*                                                 |
| Human setup            | [SETUP.md](SETUP.md)                               | *pair pending*                                                 |

Agent runtime (`AGENTS.md`, `skills/*/SKILL.md`) remains **English-only** ([ADR-0007](docs/adr/ADR-0007-runtime-docs-english-only.md)).

## What is still missing for v1

1. **Generic cross-platform PR comments** — GitHub review covered (#6); glab/Bitbucket adapters still missing.
1. **Publication and integration contract** — SARIF envelope (`data-boar-sdk`), audience exports, human gates;

   plan: `docs/plans/PLAN_KEEN_PLATYPUS_ROADMAP.md` (see [Plans and PMO](docs/README.md#plans-and-pmo-english-only)).

## License and ecosystem position

Keen Platypus is **proprietary software**: evaluation use only, all rights reserved. Read the
[LICENSE](LICENSE). It is a sidecar via `data-boar-sdk`, with the same operator Ed25519 Golden Key.
Publication and signature contracts must stay explicit and auditable; no implicit pentest mode or merge gate.

---
Links: [[project_local_llm_bestiais_plan]] · [[DOCTRINE_bestiary-as-unix-pipeline]] ·
[[herding-vicuna-SOUL-and-doctrine.pt_BR]] · [[carrion-crow-SOUL-and-roadmap.pt_BR]] ·
[[project_zero_agent_harness_sandbox_degraded]].
