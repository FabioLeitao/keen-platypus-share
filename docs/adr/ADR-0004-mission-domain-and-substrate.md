# ADR 0004 — Mission domain and substrate

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — KP-specific fact set extracted from `docs/SOUL.md` (issue #60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.
- **2026-10-09:** Amendment — "three missions" is now the set of missions by color. See [ADR-0009](ADR-0009-mission-color-taxonomy.md) Amendment (2026-10-09). Decision 1 above stays as history.

## Context

Applying the 4-criteria heuristic (the same one used to decide Herding Vicuna):
metatron-like (recon), greptile-like (code review), and strix-like (pentest, opt-in) are
not genuinely different mechanisms at the output stage — they are missions of the SAME
bestial, routed by Herding Vicuna. Source: `docs/SOUL.md` §"O domínio".

On substrate: the currently recommended harness is `zero` (Gitlawb), for being available
and validated — in the operator's doctrine words:

> *"ele não é requisito arquitetural. O KP deve manter o contrato de missão/skill
> independente do harness"*

`dsh` was tested on 2026-09-03 with worse results (hallucination, empty skill catalog),
which is why it is not the recommendation today — but the door is not closed: should `dsh`
mature, or another harness be chosen, it can provide the session and capabilities without
changing the doctrine.

## Decision

1. Keen Platypus is **one bestial, three missions** (metatron-like recon, greptile-like
   code review, strix-like pentest opt-in) — routed missions, not separate mechanisms.
2. `zero` is the **current recommendation, not an architectural requirement**. The
   mission/skill contract stays harness-independent.

## Consequences

- **Positive:** A harness can be swapped (matured `dsh`, client-chosen runner) without
  rewriting doctrine, skills, or mission contracts.
- **Ongoing:** If the recommendation changes on evidence, it returns here as an amend
  with the new test results — never as a silent default swap.

## Amendment (2026-09-17)

The name "strix-like" (used throughout this ADR for the Stage 5 mission/skill) has been
renamed to **"deep-test"** — matching the wrapper binary name (`bin/kp-deep-test`) that already
existed under that name. "Strix" is a third-party product (github.com/usestrix/strix); naming
KP's own skill/artifact after it read as claiming the brand, which was never the intent —
inspiration and comparison in prose remain fine and are used throughout KP's docs. This
amendment does not change any decision recorded above, only the artifact's name going forward.
See `skills/deep-test/SKILL.md` (renamed from `skills/strix-like/`).

## Amendment (2026-10-09)

Decision 1's "one bestial, three missions" stays as the 2026-09-10 record. From this date the
mission set is the color table in the README (blue recon and vuln scan, blue code and supply
chain, orange code review, red pentest, white governance and GRC, purple red↔blue loop). Colors
and what is built versus planned are [ADR-0009](ADR-0009-mission-color-taxonomy.md) Amendment
(2026-10-09). This amendment does not rewrite the decisions above.

## References

- `docs/SOUL.md` §"O domínio"
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)
