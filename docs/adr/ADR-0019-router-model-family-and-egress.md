# ADR 0019 — Router model family, egress, and per-call model provenance

- **Status:** Proposed
- **Date (UTC):** 2026-11-16
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-16:** Proposed — design of task 5.5
  ([#465](https://github.com/FabioLeitao/keen-platypus-share/issues/465), `docs/desenho/5.5.md`). It follows the
  operator's decisions of 2026-11-16. The decision that `auto` is its own family, distinct from GPT, is
  recorded on #465.
- **2026-11-17:** Proposed, revised — the operator's decisions recorded on #465 on 2026-11-16: the
  source order of the served model (session, then proxy, then alias, comment at 14:03), and the answers
  "a" and "b" to the design's two questions (comment at 18:35). Decisions 5 to 8 below were added or
  rewritten. Ratification (Accepted) is the operator's act.
- **2026-11-17:** Proposed, revised — design of task 5.12
  ([#475](https://github.com/FabioLeitao/keen-platypus-share/issues/475), `docs/desenho/5.12.md`), after the
  post-merge review of PR #474 found that Decision 2 failed open without a usable family table. Decision 9
  was added. Still Proposed.

## Context

The operator runs GPT as the decider and the `freellmapi-auto` profile (model `auto`) as an independent
second opinion. Probes on 2026-11-16 showed four facts:

1. A plain `match` alias `auto` would classify `gpt-4-auto` and `autoglm-x` as `auto`, because the
   longest alias at a token start wins.
2. `SelectDifferentFamily` ignores the stage `profile`. With external consent it picked another
   profile, not `auto`.
3. The `auto` profile is at `localhost`, so `ProfileIsExternal` called it local. It would have sent
   prompts without redaction or consent to a router that served them from several outside vendors.
4. Neither the ACP prompt response nor `stream-json` carries the served model. The harness session
   `events.jsonl` does, as `provider_usage.payload.resolvedModel`.
5. The FreeLLMAPI proxy logs every upstream request in its SQLite `requests` table, in WAL mode: end
   time (UTC, 1 s resolution), latency, status (each failover attempt is its own `error` row), platform,
   `model_id`, token counts and the client user agent. Its token counts matched the zero session
   `provider_usage` counts exactly. The table has no request id that the client sees.

## Decision

1. A family entry may carry `exact`. These names are compared with the whole configured model name of
   the profile, case-insensitively and trimmed, without tag normalization. An exact match beats any
   `match` alias. `auto` is `{"id": "auto", "exact": ["auto"], "egress": "external"}`.
2. A family entry may carry `"egress": "external"`. A profile whose configured model belongs to such
   a family is external whatever its host. External means consent (`--allow-external-tier`) and
   redaction before sending (ADR-0014).
3. A `per_claim` stage with `require_different_family: true` and a `profile` uses only that profile
   for the second opinion. It still fails closed to `UNVERIFIABLE` on an unknown profile, an unknown
   family, the same family as the confirmer, or external egress without consent.
4. The served model and token counts of each call are read from the harness session events. The path
   is a single configurable point, `KP_HARNESS_SESSION_EVENTS`, with a `{session}` placeholder. The
   read is bounded by the byte offset before the call and takes only `provider_usage` lines. It is
   recorded as `models_responded`, empty when not reported and never presumed.
5. The ADR-0015 combination rule is unchanged: a second opinion that refutes a confirmed claim still
   makes it `refuted` (operator, #465, answer "b"). The per-stage answers of a claim are recorded
   (`opinions`), each with its served model and model source, and shown when they disagree.
6. **Model source order.** For each call, the served model comes from exactly one source, recorded as
   `model_source`: the harness session (`session`) when it reports a resolved model; else the proxy log
   (`proxy`) when the join matches; else only the alias (`alias`), shown as unresolved. The alias is
   never written as a served model.
7. **Proxy join.** The proxy is read only for profiles whose `baseUrl` is the configured proxy URL, and
   only when the database path, the proxy URL and the client user-agent prefix are configured (no
   defaults). The read is read-only, through a fixed query on named safe columns. Rows are bounded by
   the highest id before the call, the user-agent prefix and the call's time window. A row that started
   before the call and overlaps it, two overlapping successful rows, or token totals that differ from
   another known source make the join `ambiguous`; then no model is written. The database is read
   through `libsqlite3.so.0` loaded at run time (assumption to confirm on the CI runner).
8. **Exception to ADR-0014 Decision 1** (operator, #465, answer "a"). A family with
   `"egress": "external"` is an intentional-diversity router: its served route is known only after
   sending, through the model source. It is eligible for the external tier only with consent and
   redaction, and neither can be turned off for it.
9. **The family table is a precondition, and it fails closed.** The table comes only from the installed
   KP, never from the reviewed checkout. No variable points at a table of its own; `KP_BIN` and
   `KP_ROOT` move the whole installation, table included. It must validate: `schema` 1, a non-empty `families` list, every family with a unique `id`
   and at least one name, and `egress`, when present, exactly `external`. When the table is missing,
   unreadable or invalid, every entry that can call a model (PR, `--base`, issue, ports) refuses before
   any call, with exit 1 and the path it looked at. There is no fallback to the host rule. The ladder,
   the single point every prompt passes through, also refuses a tier when no table was loaded in a
   command-line run.

## Consequences

- When the matrix names no second-opinion profile, the automatic choice may change on hosts that list
  the `auto` profile. The log shows the choice.
- The served route of a router stays unobservable before sending. Decision 8 accepts that for the
  `auto` family only. ADR-0014 is Accepted and is not edited before this ADR is ratified; on
  ratification, ADR-0014 gets a status-history line pointing to Decision 8.
- Without token counts from another source, a concurrent call with the same user agent that starts and
  ends inside the window is not detected. The security pipeline runs one review at a time.
- The proxy schema belongs to another project. A renamed column makes the proxy source unavailable;
  the review does not fail.
- The session event format belongs to the harness. If it changes, the fields come out empty and the
  review does not fail.
- Other local proxies that forward outside need their own `egress` entry.
- A broken installation stops every review (Decision 9). The security pipeline reports it as
  inconclusive, which is the intended result: no answer is better than an answer sent out unredacted.

## Related

- [ADR-0014](ADR-0014-external-egress-and-consent-policy.md)
- [ADR-0015](ADR-0015-verdict-combination-rule.md)
- [#392](https://github.com/FabioLeitao/keen-platypus-share/issues/392), the family table
- [#397](https://github.com/FabioLeitao/keen-platypus-share/issues/397), the labelled ground truth needed
  before any per-stage model change
