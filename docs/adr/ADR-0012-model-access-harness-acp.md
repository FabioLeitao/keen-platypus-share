# ADR 0012 — Model access only through a harness over ACP (harness-agnostic)

- **Status:** Accepted
- **Date (UTC):** 2026-09-26
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26).
- **2026-09-26:** Proposed — operator decision (2026-09-25) recorded in

  [`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md) (decisions
  11–13), `AGENTS.md`, and enforcement tests; issue
  [#256](https://github.com/FabioLeitao/keen-platypus-share/issues/256). ADR-0011 is reserved for the
  bilingual documentation policy; this record uses the next free number (**0012**) [V]
  `docs/adr/ADR-0011-documentation-policy-bilingual.md` present.

## Context

Keen Platypus separates **mission, evidence, and doctrine** from **session, model, and tool
capabilities** supplied by an external harness ([#50](https://github.com/FabioLeitao/keen-platypus-share/issues/50)).
`zero` is the **recommended** harness today, not an architectural lock-in: the contract must
allow another harness when the operator or client substitutes one
([V] `fpc/common/kpharnessinvoke.pas` — `DefaultHarnessCmd = 'zero'` only when
`KP_HARNESS_CMD` is unset; [V] `AGENTS.md` — route through `KP_HARNESS_CMD`, never hardcode
`zero exec ...` as the only invocation path).

On 2026-09-25 the operator required that **every LLM call** in phased review, triage, validation,
and TUI judges go through that harness, preferably over **ACP** (the same JSON-RPC-over-stdio
standard the TUI already uses), not ad-hoc HTTP to Ollama or other model endpoints
([`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md) decisions 1–2,
11). The retired Go HTTP ladder (`go/kpreview/httpchat.go`, `ladder.go`, …) was removed; [V]
those paths are absent from `go/kpreview/` (only deterministic grounding/issue helpers remain).

Implementation on this worktree ([V] unless noted [S]):

- **ACP session helper:** `go/kp-acp/main.go` documents JSON-line ops (`hello`, `session`,

  `prompt`, `quit`) and resolves the agent argv from `KP_HARNESS_ACP_CMD` (full argv) or
  `KP_ZERO_ACP_BIN` / `KP_HARNESS_CMD` (default `zero`) plus
  `KP_HARNESS_ACP_SUBCOMMAND` (default `acp`) — `agentArgv()` in `go/kp-acp/server.go`.

- **Session mode:** `go/kp-acp/server.go` sets `defaultMode = "auto"`. Read-only is the caller

  requesting `plan` (`kp-striker`, `kp-review-phased`) plus `kpacp.NewCollector(nil)`, which
  refuses edit/execute. `opSession` aborts when `SetMode` fails; the error does not claim the
  session was refused for not being read-only. See Amendment 2026-10-02 below.

- **Phased orchestration:** FPC matrix tools (`kp-review-phased`, `kp-issue-triage`,

  `kp-validate-phased`) use `fpc/common/kpharnessacp.pas` / `kpharnessinvoke.pas`; transport
  `KP_HARNESS_TRANSPORT=acp|exec` with no silent fallback ([V] bats
  `tests/bats/kp_review_phased_acp.bats`).

- **Egress consent:** external provider profiles require `--allow-external-tier` or

  `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1`; an API key alone does not authorize external egress [V]
  `fpc/common/kpreviewphased.pas`, `tests/bats/kp_review_phased.bats`,
  `tests/bats/kp_validate_phased.bats` — aligns with [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225)
  (policy gap list) and harness egress policy [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240).

- **Guard:** `tests/bats/kp_no_direct_llm_http.bats` greps the tree for LLM endpoint patterns;

  sole exception `fpc/common/kpinference.pas` (substrate health probe, no prompt). The suite runs
  via `./scripts/run-kp-tests.sh`, invoked from `./scripts/check-all.sh` [V].

Tier-0 / harness matrix work landed on `origin/main` in merge commit `2084a06` [V]
`gh pr view 252` merged 2026-09-26T03:23:34Z; [S] issue #256 cites #252 as evidence anchor.

## Decision

1. **No KP component calls a model endpoint directly.** Judgment that needs an LLM goes through

   the configured harness (ACP or explicit `exec` transport), not HTTP clients aimed at
   `/v1/chat/completions`, Ollama generate/chat APIs, OpenRouter, or equivalent. Enforcement is
   the bats guard above plus deletion of the old HTTP ladder; new direct calls are a regression.

1. **Harness selection is environmental and swappable.** The harness binary and argv are chosen

   only via documented env vars (`KP_HARNESS_CMD`, `KP_HARNESS_ACP_CMD`, `KP_HARNESS_TRANSPORT`,
   related keys in [`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md)).
   Default harness command name is `zero` when unset [V] `kpharnessinvoke.pas`; replacing the
   harness must not require editing KP source strings for a single vendor CLI.

1. **ACP is the preferred transport for multi-turn review.** KP keeps one long-lived agent per

   profile via `go/kp-acp` and shared `go/kpacp`; Pascal orchestrators do not reimplement ACP.
   `exec` remains for harnesses without an ACP server; missing helper or agent start failure is
   loud failure, not fallback to direct HTTP.

1. **Automated runs use read-only harness sessions (fail closed).** `kp-acp` opens sessions in

   `plan` mode; failure to enter read-only mode aborts the session [V] `server.go` `opSession`.
   Batch permission policy denies persistent “always” grants [V] `kpacp` collector wiring in
   `agentFor`.

   **Amendment 2026-10-02.** The sentence above is superseded. `defaultMode` is `auto`.
   Read-only means the caller requests `plan` (`kp-striker` `openSession`, `kp-review-phased`
   `OpenSessionMode`) and `Collector(nil)` denies edit/execute. `SetMode` failure aborts the
   session. Omitting mode is not a read-only refusal.

1. **External-tier model egress requires explicit consent per run.** Loopback/private profiles

   may run by default; non-local profiles are refused unless the operator passes
   `--allow-external-tier` or sets `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1`. Presence of
   `OPENROUTER_API_KEY`, `OPENAI_API_KEY`, or similar is **not** consent [V] phased bats and
   `kpreviewphased.pas` status `external_not_authorized`.

## Consequences

- **Positive:** One auditable boundary for skills, rules, models, and permissions; harness and

  provider can change without forking KP mission logic; aligns with [#50](https://github.com/FabioLeitao/keen-platypus-share/issues/50)
  and operator 2026-09-25 orders; TUI and CLIs share the same ACP-shaped path (decision 11).

- **Negative / accepted:** KP depends on a working external harness install for any LLM feature;

  CI and local tests use hermetic fake agents (`KP_HARNESS_ACP_CMD` stubs), not live models.
  Substrate health checks may still probe local inference **availability** without sending prompts
  [V] `kpinference.pas` allow-list in bats.

- **Operational:** Contributors must run `scripts/check-all.sh` (or at least `run-kp-tests.sh`)

  before claiming compliance; adding LLM HTTP to KP source will fail `kp_no_direct_llm_http.bats`.

- **Follow-on (not decided here):** Per-repo egress policy, pre-PR local review, and a KP-owned

  harness are tracked elsewhere ([#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225),
  [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240),
  [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251)).

## Alternatives considered

| Alternative                                                                               | Outcome                                                                                                                                                                                             |
| -----------                                                                               | -------                                                                                                                                                                                             |
| **KP-owned harness** (embedded agent runtime inside KP)                                   | **Rejected for now.** [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) keeps harness choice and measurement on the roadmap; YAGNI versus reusing `zero`/ACP and the existing TUI stack. |
| **Direct HTTP to Ollama / OpenAI-compatible APIs from KP** (retired `go/kpreview` ladder) | **Rejected.** Removed; decisions 1–2 and 11–12 of the phased harness plan; guard tests prevent reintroduction.                                                                                      |
| **Hard-require `zero` by name in source**                                                 | **Rejected.** Conflicts with [#50](https://github.com/FabioLeitao/keen-platypus-share/issues/50) and `AGENTS.md`; default env only.                                                                          |

## References

- Issues: [#50](https://github.com/FabioLeitao/keen-platypus-share/issues/50),

  [#256](https://github.com/FabioLeitao/keen-platypus-share/issues/256) (this ADR),
  [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225),
  [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240),
  [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) (context only),
  [#205](https://github.com/FabioLeitao/keen-platypus-share/issues/205),
  [#208](https://github.com/FabioLeitao/keen-platypus-share/issues/208).

- `AGENTS.md` — “Harness-agnostic, always”.
- [`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md) — decisions

  1–13 (especially 7–8, 11–13).

- Code: `go/kp-acp/main.go`, `go/kp-acp/server.go`, `go/kpacp/`, `fpc/common/kpharnessinvoke.pas`,

  `fpc/common/kpharnessacp.pas`, `fpc/common/kpreviewphased.pas`, `tests/bats/kp_no_direct_llm_http.bats`,
  `tui/kp_tool.go` (judges call KP CLIs, not HTTP clients).
