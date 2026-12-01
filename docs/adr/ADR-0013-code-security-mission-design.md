# ADR 0013 — `code-security` mission design (architecture decisions)

- **Status:** Accepted
- **Date (UTC):** 2026-09-26
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-26:** Context refreshed after M0 code landed (`go/kp-inventory`, `go/kpreceipt`); no change
  to the decisions.
- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26). The plan's open
  operator decisions (dates, budgets, marker repo, M3 harness defaults, forge order) stay with the
  plan.
- **2026-09-26:** Proposed — freezes architecture decisions from

  [`PLAN_KP_CODE_SECURITY_MISSION.md`](../plans/PLAN_KP_CODE_SECURITY_MISSION.md) (Accepted
  2026-09-26) for [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) acceptance item
  “design ADR”; issue [#257](https://github.com/FabioLeitao/keen-platypus-share/issues/257). Number **0013**
  follows ADR-0012 (harness boundary) [V] `docs/adr/`.

## Context

Epic [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) asks for a **short ADR** that
records mission architecture while the plan remains the durable spec. Thread comments
2026-09-24 15:48Z (phase I/O table) and 15:59Z (KP vs harness escalation — credential present is not
consent; no implicit external fallback) are absorbed here and in the plan, not re-derived.

**Durable spec:** [`PLAN_KP_CODE_SECURITY_MISSION.md`](../plans/PLAN_KP_CODE_SECURITY_MISSION.md) —
principles, pipeline, contracts, milestones M0–M5, adapters, and evaluation corpus. This ADR does
not duplicate that material.

**Precursors on `main` ([V] this worktree):** `kp-code-review` (deterministic scanners via FPC);
`kp-review-phased` / `kp-issue-triage` / `kp-validate-phased` (harness/ACP judgment,
`templates/kp-review-phased/*.json` with `candidates` → `validate` → `refute`);
`--allow-external-tier` / `external_not_authorized` in `fpc/common/kpreviewphased.pas`; `osv-scanner`
in `scripts/check-all.sh`; semgrep failure ≠ lint finding in `fpc/common/kpcodereview.pas` /
`tests/bats/kp_code_review_semgrep.bats`. On branch `epic/docs-plans-sweep` (local, unpushed) [V]:
`go/kp-inventory` / `kp-inventory` (read-only repo inventory, #231) and `go/kpreceipt` /
`kp-receipt-validate` with `schemas/kp-run-receipt.v1.schema.json` (#230) are **implemented but not
shipped** (not on `origin/main` until merged). **Full per-candidate state machine** (#239) and an
end-to-end receipt **producer** are still open per the plan.

## Decision

1. **Three surfaces, shared components, separate snapshots.** Pre-PR local, post-PR, and periodic

   scans reuse the same pipeline building blocks but each run keeps its **own** scope, grounding,
   and run receipt — a periodic scan is never presented as a diff review. Detail:
   plan §**Surfaces** and §**Security reviewer phases** (intro paragraph).

1. **Deterministic evidence first; LLM only opt-in.** Scanners and deterministic validators produce

   candidates and may refute; an LLM never **confirms** a finding alone. Detail: plan §**Principles**
   (items 1–2), §**Pipeline stages**, M3 milestone (#239–#242).

1. **Five coverage states on every tool row.** `not_applicable`, `not_installed`, `not_authorized`,

   `failed`, `completed` — failed or missing tools are never reported as clean findings. Detail:
   plan §**Contracts → Coverage states**. Partial today: `kp-code-review` distinguishes absent vs
   failed vs success [V]; full five-state receipt is #230/#232.

1. **Per-candidate state machine with a hard attempt cap.** States:

   `suspected` → `validating` → `confirmed` | `dismissed` | `inconclusive` (HITL). While
   `validating`, at most **three recorded attempts per prescribed tool** on that candidate; LLM
   output alone cannot set `confirmed`. Detail: plan §**Contracts → Candidate states** and §**Security
   reviewer phases** (phase 5 row). Precursor matrix vocabulary: plan §**Candidate states** last
   paragraph (`CONFIRMED` / `REFUTED` / `UNVERIFIABLE` in templates).

1. **Per-repository policy, consent, and egress.** Local-first is KP policy, not a property of any

   one harness. External tier requires explicit opt-in (`--allow-external-tier` /
   `KP_REVIEW_LADDER_ALLOW_EXTERNAL` today on phased tools [V]); **API keys in the environment are
   not consent** ([#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) comment 2026-09-24
   15:59Z). KP defines common semantics; the harness adapter translates without parallel undeclared
   escalation (#240). Egress is recorded on the receipt without payload content. Detail: plan
   §**Principles** (4), §**Run receipt** `egress[]`, M3 #240; policy [ADR-0014](ADR-0014-external-egress-and-consent-policy.md)
   (Accepted).

1. **Issue dedup produces proposals only.** Periodic and delivery paths may dedupe against baseline

   and open issues, but **humans** open issues; `wontfix` is not reopened without opt-in. Detail:
   plan §**Surfaces** (periodic row), §**Non-goals**, M4 #244 to-dos.

1. **No auto-fix, push, or merge authority.** Remediation (patch loops) is a **separate mode**

   (phase 7), not an automatic exit from review. Detail: plan §**Non-goals**, §**Security reviewer
   phases** (phase 7 row).

### Phase table (inputs, outputs, transitions)

*Authoritative copy and narrative: plan §**Security reviewer phases — inputs, outputs, transitions**.*

| Phase                           | Primary inputs                                                                                       | Primary outputs                                                                   | Valid transitions                       |
| ---                             | ---                                                                                                  | ---                                                                               | ---                                     |
| 1 · Snapshot + authorization    | Repo, mission, immutable `base_sha`/`head_sha`, scope, permissions; post-PR: metadata, diff, threads | Authorized snapshot or **incomplete** run (fail-closed)                           | → 2 if complete; else stop with receipt |
| 2 · Code inventory              | Snapshot tree (read-only)                                                                            | `inventory_digest`, signals, host tool availability                               | → 3                                     |
| 3 · Tool plan                   | Inventory × mission                                                                                  | Adapter list + justification signals; explicit egress opt-in                      | → 4                                     |
| 4 · Deterministic fan-out       | Snapshot, tool plan                                                                                  | Structured **candidates** (not confirmed findings)                                | → 5 per candidate                       |
| 5 · Per-candidate validation    | One candidate (parallel across independent candidates)                                               | `confirmed` / `dismissed` / `inconclusive`; ≤ 3 attempts per tool in `validating` | → 6 when resolved or escalated          |
| 6 · Synthesis + delivery        | Adjudicated candidates + coverage                                                                    | Report + receipt; optional delivery (opt-in)                                      | End                                     |
| 7 · Remediation (separate mode) | Human-accepted finding                                                                               | Patch + independent re-verification                                               | **Not** from phases 1–6                 |

## Consequences

- **Positive:** One auditable contract for Lab-Op pre-PR work (#225 M1 exit) and later forge/product

  surfaces without re-litigating principles each slice.

- **Negative / accepted:** Large implementation surface (#229–#246) remains in the plan and GitHub

  milestones; this ADR does not schedule dates or assign executor beyond the plan owner block.

- **Governance:** Accepting this ADR does not Accept the plan again; both can be Proposed/Accepted

  independently, but implementation must track the plan sections cited above.

## Alternatives considered

| Alternative                                 | Outcome                                                                                                                                                      |
| ---                                         | ---                                                                                                                                                          |
| Plan-only (no ADR)                          | **Rejected for #225 AC** — decisions were scattered across comments; ADR is the freeze layer ([#257](https://github.com/FabioLeitao/keen-platypus-share/issues/257)). |
| Full spec duplicated in ADR                 | **Rejected** — plan stays canonical; ADR stays short.                                                                                                        |
| LLM-first review without deterministic gate | **Rejected** — contradicts epic principles and dogfood lessons in #225.                                                                                      |

## References

- Plan: [`PLAN_KP_CODE_SECURITY_MISSION.md`](../plans/PLAN_KP_CODE_SECURITY_MISSION.md) (Accepted

  2026-09-26).

- Issues: [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225),

  [#257](https://github.com/FabioLeitao/keen-platypus-share/issues/257), milestones #229–#246 (indexed in
  plan §**Milestones and to-dos**).

- Related ADRs: [ADR-0005](ADR-0005-mechanical-vs-judgment-pipeline.md),

  [ADR-0012](ADR-0012-model-access-harness-acp.md) (harness egress boundary for judgment layers).
