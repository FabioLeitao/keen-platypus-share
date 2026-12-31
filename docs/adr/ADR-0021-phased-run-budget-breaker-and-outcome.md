# ADR 0021 — Phased review: per-profile breaker, run budget, signals and outcome

- **Status:** Proposed
- **Date (UTC):** 2026-11-24
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-24:** Proposed — designs of tasks 5.24
  (#498 (dev repo issues #498), `docs/desenho/5.24.md`) and 5.25
  (#499 (dev repo issues #499), `docs/desenho/5.25.md`). The defaults
  marked as assumptions (S1 to S6 in the designs) wait for the operator.
- **2026-11-25:** Amended (item 2) by the correction of task 5.36
  (#515 (dev repo issues #515)) after its first real run: on a PR of 57
  files the serial stage 1 used 285 s of the 240 s budget and no LLM question ran. The LLM budget now
  counts from the end of stage 1; the deadline still bounds the whole run, stage 1 included. With
  stage 1 complete, a run whose LLM calls all failed is `partial` (exit 0), not `failed`.
- **2026-12-01:** Proposed amendment (items 2 and 3) by the design of task 5.44
  (#530 (dev repo issues #530), `docs/desenho/5.44.md`) after three field runs
  where one slow external call (the probe at 180 s, a `validate` at 204 s) ate the 240 s budget. Under a budget,
  a call to an external profile gets its own ceiling, a fixed share of the budget (defaults 25 % for a question,
  10 % for the probe, assumptions S5.44-1/2 for the operator). Local profiles keep the old rule, so a cold local
  model still loads. A cut is a `timeout` failure of the profile and counts for the breaker. Revised the same day
  by the operator: the first ceiling cut of a question or validation gets one immediate retry on the same profile,
  with the same ceiling, before the next tier, only while more than one ceiling of budget remains and the breaker
  is closed; never a third attempt, and never for the probe or other timeouts. After that the question moves to
  the next tier; unanswered, its reason is `call_capped`, which adds `budget_exhausted` to `outcome.reasons`.
- **2026-12-03:** The operator decided assumption S5.44-1: the default of `KP_REVIEW_PHASED_CALL_CAP_PCT` is
  **100 %**, with no percentage floor (range 1..100, the 1 s minimum stays); whoever wants a lower ceiling sets it
  (#533 (dev repo issues #533), issuecomment-7388938778, "100 is my request"; the
  no-floor rule and the reason came through the project manager's dispatch of the same day, quoting the operator).
  The 25 % above was an unmeasured assumption; the operator's reason is usage experience across his projects, not a controlled
  measurement. With 100 the question ceiling equals the budget, so by default there is no cut, no retry and no
  `call_capped`, and the remaining budget is the only limit, as before 5.44. The probe ceiling (10 %) is unchanged.

## Context

On 2026-11-24 a `kp-review-phased` run behind the cyber-senior pipeline hit `usage limit has been reached`
on ladder tier 1 21 times in a row, about 65 s each, then died at the caller's 60 min `timeout` with no
report and no verdict. The ladder (`RunLadder`) keeps no memory of a failure between questions, the KP has
no notion of the caller's time limit, and the report has no machine-readable reason for an incomplete run:
the pipeline only sees `status` and the claim verdicts.

## Decision

1. **Failure class and per-profile breaker.** Each failed harness call gets a class. `usage limit has been
   reached` is permanent: the profile is skipped for the rest of the run after the first occurrence. Any
   other class opens the breaker after N consecutive failures of the same class (default 3,
   `KP_REVIEW_PHASED_BREAKER_N`). An answer, valid or not, resets the count. The breaker is run-scoped and
   lives in `RunLadder`, so it covers every entry and every ladder.
2. **Run budget.** The caller passes its hard limit (`KP_REVIEW_PHASED_DEADLINE_S`); the KP budgets a share
   of it (default 80 %, `KP_REVIEW_PHASED_BUDGET_PCT`) for the LLM, measured from the end of the
   deterministic stage 1 and never past the deadline counted from the start of the run (amended
   2026-11-25, #515; it used to be measured from the start, so a slow stage 1 ate the budget). Stage 1 is
   bounded by the deadline itself: each file gets at most what is left of it, and a cut stage 1 ends the
   run `partial` with stage 2 not run. Under a budget, a call to an external profile is also cut at its
   per-call ceiling, and the first such cut of a question is retried once on the same profile (amended 2026-12-01, #530). Past the budget no new call starts, the call in flight is cut to
   what remains, and the run closes with its report and a partial coverage line. The `status` rule: a cut
   in the per-file stage makes the run `partial`, or `failed` when no call answered and stage 1 is not
   complete (with stage 1 complete it is `partial`, exit 0, #515); a cut in a per-claim stage leaves the
   claims `unverified`. A cut run is never conclusive. Without a deadline nothing changes.
3. **Tier 1 probe.** Before stage 2 the KP sends one fixed prompt to the first profile, through `RunLadder`
   (same egress gates). It feeds the breaker and stays out of `calls[]`.
4. **Signals and outcome.** The report carries `signals[]` (each claim, capped claim and classified scanner
   finding, with state `raw` / `validated` / `refuted` / `unverifiable` / `not_evaluated` and the reason),
   `unanswered[]` and `outcome` (`conclusive`, an enumerated `reason` with fixed precedence). The KP still
   emits no verdict: the verdict stays with the caller. The report is now also written when stage 2 stops
   with `status` `error`; earlier exits stay without a report.
5. **Chronic diagnosis.** A local state file (`KP_REVIEW_PHASED_HISTORY`, one per user and machine, enums
   only) records each outcome. When the last N outcomes (default 3) are inconclusive for the same reason, the
   KP says so on stdout and in `outcome.chronic`. It never re-runs anything and never changes `status` or
   the exit code.

## Consequences

- A blocked tier costs one call per run instead of one per question; a slow run ends with a report.
- The report schema grows with optional fields; `schema_version` stays `1.0`. The Go validator, which
  refuses unknown fields, is updated in the same change.
- The caller must pass `KP_REVIEW_PHASED_DEADLINE_S` to get the budget, and may map `outcome.reason` to its
  own verdict reason. Both are caller changes, outside this repository.
- The harness's own retries before it reports a usage limit are untouched; the call that opens the breaker
  still pays them.
