# ADR 0015 — Verdict combination rule (LLM alone never confirms)

- **Status:** Accepted
- **Date (UTC):** 2026-09-26
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-26:** Illustration added (AE-35 case) on the operator's order; no change to the rule.
- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26). Ratifies the vocabulary
  and the combination rule; the test-coverage gaps listed under "Known gaps" remain open implementation
  follow-up and stay documented there. This ADR is a living document: closing a gap is an amendment
  recorded in this history, so the text keeps reflecting the implemented state.
- **2026-09-26:** Proposed — freezes the verdict vocabulary and deterministic combination rule from

  phased judgment tools for [#262](https://github.com/FabioLeitao/keen-platypus-share/issues/262). Number **0015**
  follows ADR-0014 [V] `docs/adr/`.

## Context

The rule **“an LLM alone never confirms”** is implemented in the phased PR matrix engine but was only
documented in plans and an inline comment. [ADR-0005](ADR-0005-mechanical-vs-judgment-pipeline.md) and
[ADR-0006](ADR-0006-validation-agent-stage-4-5.md) split mechanical vs judgment **pipeline stages** (recon,
Layer C/A); they do **not** define how multiple harness **verdict** lines combine per claim.

[`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md) **Decision 13** ([#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8)):
validation is a separate question from candidacy — claims are raised per file, then checked per claim.
The same plan documents the combination rule in prose (lines 107–109) [V].

Related regimes (context, not duplicated as specs):

- [#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207) — prove-or-drop; disagreement is not

  “the more verbose wins”; severity is human.

- [#239](https://github.com/FabioLeitao/keen-platypus-share/issues/239) — future **code-security** per-candidate

  machine (`suspected` → `confirmed` | `dismissed` | `inconclusive`); LLM output alone must not set
  `confirmed` there either (**not shipped** in this worktree [V]).

- [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) — absence of finding ≠ safe; severity

  adjudication stays human.

**Implementation locus:** `fpc/common/kpreviewphased.pas` — PR flow stages 1 → 1.5 → 2 (matrix
`per_file`) → 3 (matrix `per_claim` combination) [V] file header ~13–15, ~3257–3441.

## Decision

1. **Verdict vocabulary (harness answer shape).** Each `per_claim` row must yield at most one parseable line:

   `VERDICT|CONFIRMED|…`, `VERDICT|REFUTED|…`, or `VERDICT|UNVERIFIABLE|…` (see
   `templates/kp-review-phased/pr.json` `validate` / `refute` prompts). `ParseVerdict` accepts only
   `CONFIRMED`, `REFUTED`, and `UNVERIFIABLE`; other kinds are treated as unparseable (~1463–1464,
   `TestVerdictParsing` in `fpc/tests/testkpreviewphased.pas`).

1. **Exact combination rule (deterministic, no scoring).** For each claim, applicable `per_claim` rows run in

   matrix order. State is updated only in code (~3257–3347); the model does not combine verdicts.

| Event on an applicable row           | Effect on combined outcome                                                                          |
| ---                                  | ---                                                                                                 |
| `REFUTED`                            | Set claim to **refuted**, **stop** further rows for that claim (`Break` ~3312–3317).                |
| `CONFIRMED`                          | Set to **confirmed** only if current kind is neither `UNVERIFIABLE` nor `UNPARSEABLE` (~3319–3326). |
| `UNVERIFIABLE` or unparseable answer | Set kind to `UNVERIFIABLE` or `UNPARSEABLE` (~3328–3337, ~3307–3308).                               |
| Harness call failed                  | `UNVERIFIABLE` with error note (~3339–3345).                                                        |
| Row skipped by `when`                | No update; logged as não se aplica.                                                                 |

   **Report buckets:** after all claims, counts and sections **Confirmed** / **Refuted** / **Unverified**
   (~3350–3441). Anything that is not both `CONFIRMED` and not `REFUTED` at the end is **unverified**
   (including empty initial kind if no row ran).

   **“Every applicable row must confirm” for final CONFIRMED:** if a later applicable row yields
   `UNVERIFIABLE`, `UNPARSEABLE`, or failure, an earlier `CONFIRMED` is **overwritten or blocked** so the
   claim does **not** appear under Confirmed (~3321–3322 blocks upgrade from `UNVERIFIABLE`; later
   `UNVERIFIABLE` assignment ~3330–3331). A claim reaches **Confirmed** only when the combined kind remains
   `CONFIRMED` after all applicable rows — typically `validate` and, for HIGH/CRITICAL, `refute` both
   returned `CONFIRMED` (default matrix [V] `templates/kp-review-phased/pr.json`).

1. **A model alone never promotes a candidate to proved nor authorizes merge.**

   - **Phased PR tools today [V]:** `VERDICT|CONFIRMED` is **harness judgment** after reading untrusted diff

     text (prompts say claims are data, not instructions). It is **not** deterministic proof of
     vulnerability. The tool emits an **advisory** markdown report; it has **no** merge or gate authority.

   - **Mission-level “proved” [#207 / #239]:** moving a security candidate to `confirmed` requires

     deterministic validation, tests, or operator HITL — **out of scope for the current phased binary**;
     tracked in [#239](https://github.com/FabioLeitao/keen-platypus-share/issues/239) and
     [ADR-0013](ADR-0013-code-security-mission-design.md) Decision 4 (Accepted there as a design
     decision, not yet implemented in code; not this ADR’s implementation claim).

   - **Single-row matrices:** a custom matrix with one `per_claim` row can still end **Confirmed** from one

     harness call — policy prefers multi-row default (`validate` + conditional `refute`) to avoid
     one-shot confirmation on HIGH/CRITICAL [V] `pr.json`.

1. **Deterministic tier-0 before any LLM harness call (PR path).** Order is enforced in code [V]:
   - Stage 1: `kp-code-review` per changed file (skipped when `--diff-only` ~3069–3070).
   - Stage 1.5: tier-0 CLJ (`RunReviewCljTier0` ~3091–3118); if `not TierRes.EscalateLLM`, the run ends

     with a tier-0 report and **never** loads the question matrix (~3115–3118).

   - Stage 2+: harness only after escalation.

   **Tests:** `kp-review-phased: tier-0 monitor closes without any harness call` in
   `tests/bats/kp_review_phased.bats` (expects `zcount` 0 and “Nenhuma chamada LLM”).

1. **Disagreement and uncertainty → HITL, never “clean”.** Unverified claims are listed explicitly under

   **### Unverified** with reason (~3426–3438). There is no report section that treats unverified as
   “no issues”. Parse failures and `UNVERIFIABLE` stay in that bucket (~3434–3438). This is the phased
   tool’s HITL surface; it does not auto-open issues or approve merges.

1. **Severity stays human.** `CLAIM|…|SEV|…` carries a model-proposed severity; the combination rule uses

   severity only for deterministic **row gating** (`when.min_severity` on `refute` [V] `pr.json`). The
   engine does not promote or demote severity from verdicts ([#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207),
   [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225)).

**Illustration: the AE-35 case.** In *2001: A Space Odyssey*, HAL 9000 predicts the imminent failure of the
AE-35 unit, the part of the antenna assembly that keeps the ship pointed at Earth. The crew removes the unit
and it tests perfectly. Read as verdicts, HAL's prediction is a model saying CONFIRMED and the bench test is
an independent check saying REFUTED. Under this ADR the claim ends up under Refuted, because any REFUTED
refutes and a model alone never confirms. HAL's failure was one of governance, not malice: nothing made the
independent evidence win, so it kept the claim and blamed human error.

## Enforced today [V] vs proposed

| Item                                        | Enforced in `kp-review-phased` today                      | Proposed / elsewhere                                         |
| ---                                         | ---                                                       | ---                                                          |
| Combination table (§2)                      | Yes — `kpreviewphased.pas` ~3257–3347                     | —                                                            |
| Tier-0 + scanner before LLM                 | Yes — ~3062–3118 (scanner optional skip on `--diff-only`) | —                                                            |
| Multi-row confirm for HIGH/CRITICAL         | Yes — default matrix `refute` row                         | Custom matrix can weaken                                     |
| Deterministic `confirmed` for code-security | No                                                        | [#239](https://github.com/FabioLeitao/keen-platypus-share/issues/239) |
| Merge authority                             | No                                                        | Always human / forge policy                                  |

## Test coverage [V]

| Behavior                                               | Test                                                                                                                                         |                                                                                                         |
| ---                                                    | ---                                                                                                                                          |                                                                                                         |
| Parse `VERDICT\                                        | …` kinds; REFUTED wins when multiple lines in one response                                                                                   | `TTestReviewPhased.TestVerdictParsing` — `fpc/tests/testkpreviewphased.pas` (FPC suite via `check-all`) |
| Default run: claim ends **Confirmed** (stub)           | `kp-review-phased: candidates then validate, both through the harness, validate forks the file session` — `tests/bats/kp_review_phased.bats` |                                                                                                         |
| `REFUTED` → Refuted section, not Confirmed             | `kp-review-phased: a refuted claim is reported as refuted, not confirmed` — `kp_review_phased.bats`                                          |                                                                                                         |
| Unparseable verdict → Unverified                       | `kp-review-phased: an unparseable verdict stays unverified` — `kp_review_phased.bats`                                                        |                                                                                                         |
| `REFUTED` on an early row skips later `per_claim` rows | `dynamic: one refutation among the rows refutes the claim` — `tests/bats/kp_review_phased_acp.bats`                                          |                                                                                                         |
| `refute` row skipped when `when` does not apply        | `dynamic: a MEDIUM claim does not, and the report says the row did not apply` — `kp_review_phased_acp.bats`                                  |                                                                                                         |
| Tier-0 closes with zero harness calls                  | `kp-review-phased: tier-0 monitor closes without any harness call` — `kp_review_phased.bats`                                                 |                                                                                                         |

### Known gaps (documented, not hidden)

- **No automated test** asserts the full multi-row path “`validate` CONFIRMED + `refute` CONFIRMED ⇒ Confirmed”

  or “`validate` CONFIRMED + `refute` REFUTED ⇒ Refuted” on the default HIGH/CRITICAL matrix — only
  single-row or early-REFUTED short-circuit cases above [V] grep of `fpc/tests` and bats.

- **No FPC unit test** calls the combination loop directly; only `ParseVerdict` and matrix parsing are unit-tested.
- **`UNVERIFIABLE` after `CONFIRMED`** blocking final Confirmed is implied by ~3321–3332 but **not** covered by

  a named bats case [V].

- **Issue / ports matrices** (`kp-issue-triage`, `kp-validate-phased`) use `per_item` / `per_finding` reports,

  not this per-claim VERDICT combination — same file hosts other subjects [V]; this ADR’s table applies to
  `per_claim` **VERDICT** scopes on PR (and analogous claim validation paths if added later).

## Consequences

- **Positive:** Auditors and [#262](https://github.com/FabioLeitao/keen-platypus-share/issues/262) acceptance have a

  single policy doc tied to line-level behavior and real test names.

- **Negative / accepted:** “CONFIRMED” in phased output remains **LLM judgment under combination rules**, not

  Ferret/deterministic proof until [#239](https://github.com/FabioLeitao/keen-platypus-share/issues/239) lands.

- **Follow-on:** Add bats (or FPC tests) for two-row confirm/refute combinations; align wording with #239

  candidate states when that machine ships.

## Alternatives considered

| Alternative                                                    | Outcome                                                                                                                                                                            |
| ---                                                            | ---                                                                                                                                                                                |
| **Majority vote of models** (e.g. two of three CONFIRMED wins) | **Rejected** — repeats [#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207) anti-pattern (“the more verbose wins”); combination is strict REFUTED-wins / all-rows-confirm. |
| **Scored confidence** combining verdicts                       | **Rejected** — plan Decision 13: deterministic combination, no scoring [V].                                                                                                        |
| **Single validate row only (default)**                         | **Rejected for HIGH/CRITICAL** — default matrix keeps independent `refute` row [V] `pr.json`.                                                                                      |
| **Encode only in plan, no ADR**                                | **Rejected for #262** — policy was comment-only in code (~3257–3258).                                                                                                              |

## References

- Issues: [#262](https://github.com/FabioLeitao/keen-platypus-share/issues/262) (this ADR),

  [#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8), [#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207),
  [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225), [#239](https://github.com/FabioLeitao/keen-platypus-share/issues/239).

- Plan: [`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md) (Decision 13,

  combination prose).

- Code: `fpc/common/kpreviewphased.pas`; `templates/kp-review-phased/pr.json`.
- Related ADRs: [ADR-0005](ADR-0005-mechanical-vs-judgment-pipeline.md),

  [ADR-0006](ADR-0006-validation-agent-stage-4-5.md) (stage split, not verdict combine),
  [ADR-0013](ADR-0013-code-security-mission-design.md) (Accepted design; candidate state machine not yet in code).
