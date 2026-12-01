# ADR 0020 — Deterministic grounding of per-claim questions

- **Status:** Proposed
- **Date (UTC):** 2026-11-17
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-17:** Proposed — design of task 5.6
  ([#466](https://github.com/FabioLeitao/keen-platypus-share/issues/466), `docs/desenho/5.6.md`).
- **2026-11-17:** Proposed, revised — design of task 5.11
  ([#473](https://github.com/FabioLeitao/keen-platypus-share/issues/473), `docs/desenho/5.11.md`). Decision 3 was
  rewritten: the deterministic check now reads the excerpt, after its duration rule was fixed. Still
  Proposed.

## Context

The per-claim questions of `kp-review-phased` (`validate`, `refute`, `second_opinion`) receive the claim
and an `{evidence_note}`. With a checkout, the note only told the model to use its read tools. On the ACP
transport there is no `fork`, so these questions run in a new session that never saw the diff. In the
cyber-senior measurement of 2026-11-16, an obvious planted SQL injection ended `unverified` with a
checkout ("the prompt provides no code") and `confirmed` with `--diff-only`, whose note carries the diff.

## Decision

1. The note of every per-claim question carries, deterministically, a numbered excerpt of the claimed
   lines and the diff of the file, on every transport and in both modes. Read tools stay allowed as a
   complement, never as the only source of evidence.
2. The excerpt comes from the new side of the diff that is already in memory. The claim location is
   model text: it is only a lookup key among the diff files, and no path taken from it is opened.
3. The deterministic check that can turn a `CONFIRMED` into `REFUTED` does not report when in doubt,
   and with an excerpt it reads only the excerpt, only at the claim's own lines:
   - a duration is a number with a unit (`s`, `ms`) on word boundaries, so `md5sum` and `k8s` are not;
     it is missing only when the code line has a numeric literal and none states the same duration in
     seconds or milliseconds, and the line was not cut;
   - the cited line is the word `line` and a number, and it is checked only when it is inside the
     claim's line range; only the duration rule applies there, because the claim's line comes from the
     candidates stage, which sees the raw diff and can be off by one. The empty-line and lone-brace
     rule stays on the path without an excerpt;
   - accepted residual: an unrelated literal on the same line (`retries=3`) can still make a stated
     duration look missing;
   - without an excerpt (cited file not in the diff, line outside the hunks) the check keeps its
     previous evidence;
   - when the check turns a confirmation over, the recorded opinion is the model's own answer; the
     reason stays in the claim's verdict note. ADR-0015 is unchanged.

## Consequences

- Per-claim prompts grow by the size of the file diff, on every tier. External tiers get it redacted
  (ADR-0014).
- With a checkout, the deterministic check compares the note with the real code of the claimed line,
  for durations only. It catches fewer hallucinations than a broader rule would, by design: a false
  `REFUTED` drops a true finding from a security review.
- Lines outside the diff context and the callers are still not in the prompt. Showing them needs a file
  read guided by model text, which this ADR does not take.

## Related

- [ADR-0014](ADR-0014-external-egress-and-consent-policy.md)
- [ADR-0015](ADR-0015-verdict-combination-rule.md)
- [ADR-0019](ADR-0019-router-model-family-and-egress.md)
