# ADR 0022 — Phased review: per-run call log, enumerated refusals and optional tier-0

- **Status:** Proposed
- **Date (UTC):** 2026-11-24
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-24:** Proposed — designs of tasks 5.28
  ([#504](https://github.com/FabioLeitao/keen-platypus-share/issues/504), `docs/desenho/5.28.md`) and 5.27
  ([#503](https://github.com/FabioLeitao/keen-platypus-share/issues/503), `docs/desenho/5.27.md`). The defaults
  marked as assumptions (S7 to S13 in the designs) wait for the operator.

## Context

On 2026-11-24 the cyber-senior pipeline ran `kp-review-phased` on a SHA that was not the head of the PR.
The KP exited 2 in about 30 s, and the pipeline could only say `inconclusivo · kp-uso`: a refusal before
stage 2 writes no report, and the reason (`ref_mismatch`) was free text on stderr. Nothing recorded the
calls the KP made, so an inconclusive result could not be examined after the fact. Separately, the
licensed tier-0 (Remora) may be absent on a user's machine; today that shows only on stderr, as `failed`
in the base-mode receipt, and never in the report. Finally, runs closed by the tier-0 (`tier0_only`)
counted toward the chronic-inconclusive warning.

## Decision

1. **Per-run log.** With `--log-dir <dir>`, the KP writes one JSON Lines file per run in that directory:
   one line per tool process and per ladder tier (tried or skipped), written as soon as it ends, and a
   final `outcome` line. Lines hold enums, numbers and an allowlisted command only (executable name,
   option names, subcommands); never stderr, stdout, environment, prompt or error text. A log without the
   final line means the process died.
2. **Enumerated refusals.** Every non-zero exit before the stage-2 outcome carries an enumerated reason
   (`usage_error`, `ref_mismatch`, `stage1_failed`, `tier0_required`, …, `unclassified` as the floor), as
   one stdout line `kp-review-phased: refused reason=<r>[ arg=<option>]` and in the log. A refusal still
   writes no `--json-out` report and keeps its exit code and stderr, so the caller's
   "target failed" rule (no report plus the `kp-bin: kp-code-review falhou` line) stays decidable.
   Refusals do not enter the chronic history.
3. **Optional tier-0.** The tier-0 has an enumerated state (`resolved`, `escalated`, `skipped`, `absent`,
   `unlicensed`, `failed`) and cause, in `outcome.tier0`, in each scanner signal and in the log. It is
   never a reason for an inconclusive outcome: every state but `resolved` takes the same path as
   `escalated` (the LLM reviews everything), and `resolved` says so in `effect`. The base-mode receipt
   maps `absent` to `not_installed` and `unlicensed` to `not_authorized`.
4. **Chronic warning.** History lines with reason `llm_not_run` (closed by the tier-0) are kept but
   ignored by the detection. Consent marks a question `external_not_authorized` only when consent, and not
   the budget, left it unanswered.

## Consequences

- An inconclusive result can be examined from the caller's log, including runs refused at the start or
  killed by the caller's timeout.
- A machine without the tier-0 subscription produces conclusive runs like any other; the report says the
  tier-0 state instead of hiding it.
- The run-log schema (`schemas/kp-phased-run-log.v1.schema.json`) and the new report fields are additive;
  the Go validator is updated in the same change.
- The caller must pass `--log-dir` and may parse the `refused` line and `outcome.tier0`; both are caller
  changes outside this repository (FabioLeitao/projectAgents#117).
