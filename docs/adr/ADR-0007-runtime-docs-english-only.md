# ADR 0007 — Runtime-read files are English-only; human docs may stay pt-BR

- **Status:** Accepted
- **Date (UTC):** 2026-09-15
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-15:** Proposed by an agent — materializes as a durable ADR a rule already decided
  twice before without ever landing at this level: first as issue #28 (closed, no ADR), then
  re-broken and re-corrected live during the 2026-09-14 session (an agent added a meta-paragraph
  about this exact rule into `AGENTS.md`, which the operator had to catch and order removed).
  Written down here specifically because the issue-only version did not prevent recurrence.
- **2026-09-15:** Accepted — explicit operator ratification ("adr-0007 está otima, pode mudar
  para accepted e aplicar"), same day as proposal.
- **2026-09-26:** Partially superseded for bilingual **human** docs — [ADR-0011](ADR-0011-documentation-policy-bilingual.md)
  replaces Decision 2's "may stay pt-BR" alone with EN canonical + `.pt_BR.md` pairs for
  in-scope documentation. Decision 1 (runtime-read English-only) and Decision 3 (no inline
  meta-policy in governed files) are unchanged; ADR-0007 **Status** remains Accepted.

## Context

The model that typically executes Keen Platypus (Ollama, inside `zero`) is not a frontier model.
Spending its tokens/context/time translating pt-BR is a real cost, not a style choice (issue #28
origin). Separately, on 2026-09-14, an agent fixing an unrelated pt-BR string in `AGENTS.md` also
added a new section *documenting* the English-only rule inline, inside `AGENTS.md` itself. The
operator corrected this immediately: the rule is enforced by writing the files in English, not
by adding self-referential meta-text about the policy inside the policy-bound files.

## Decision

1. **Runtime-read files are always English (en_US or en_GB), never pt-BR:** `AGENTS.md`, every
   `skills/*/SKILL.md`, and any future skill file. These are the files a harness parses and loads
   as instructions for the model actually doing the work.
2. **Human-facing docs may stay pt-BR:** `README.md`, `SETUP.md`, `docs/LESSONS_LEARNED.md`,
   `docs/OPERATOR_PLAYBOOK.md`, `docs/plans/*`, and similar — none of these are referenced as
   runtime context by `AGENTS.md`/`SKILL.md`, so the local model never sees them. Commit
   messages, issue/PR prose, and code comments inside `bin/*` also stay pt-BR as usual; this ADR
   is scoped to files parsed as agent instructions, not to the whole repository.
3. **The rule is applied by writing the file in the required language — never documented as a
   meta-rule inside the file it governs.** A paragraph inside `AGENTS.md` explaining "this file
   must be in English" is not itself the fix; the fix is the file being in English. If this rule
   needs restating, it happens here (an ADR), not as inline commentary in the rule/skill file.

## Consequences

- **Positive:** Local-model runtime cost stays predictable (no translation overhead); the
  distinction between "instructions for the agent" and "documentation for the human operator" is
  explicit and auditable in one place, instead of re-derived per session.
- **Negative / accepted:** A contributor skimming only `AGENTS.md` won't see *why* it's in
  English without also reading this ADR — accepted, since the alternative (restating the policy
  inline) is exactly the anti-pattern this ADR exists to stop.
- **Recurrence note:** this is the second time this exact rule needed enforcing (issue #28, then
  this ADR) — if it needs correcting a third time, that's a signal the enforcement mechanism
  itself (not just the rule) needs revisiting, e.g. a CI lint pass over `AGENTS.md`/`SKILL.md`
  for non-ASCII/Portuguese-diacritic content.

## References

- Issue [#28](https://github.com/FabioLeitao/keen-platypus-share/issues/28) — first formalization, closed
  without an ADR, which is why it didn't hold.
- The term `feedback_local_models_english_only_prompts`, naming the operator's own prior
  doctrine, appears verbatim in issue #28's body (verify there — it is not a private/session
  memory reference, and this ADR asserts nothing beyond what #28 itself states).
- PR #114 — the 2026-09-14 correction that prompted this ADR.
