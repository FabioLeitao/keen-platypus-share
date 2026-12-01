# ADR 0001 — Naming locked

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — foundation/onboarding set for keen-platypus (issue #60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.

## Context

Trait → function mapping (source: `docs/SOUL.md` §"Nome"): **electroreception** (senses the
hidden by signal, without looking directly — the real platypus hunts crab/insects on the
riverbed with eyes closed, by electric field alone) plus **venom only in controlled defense**
(the male's spur is for self-defense, never for hunting — discipline, not aggression). This
maps directly onto the mission: **authorized and never destructive** recon/pentest (the
`security-recon` skill — "recon only, never exploit" is a hard rule since day one), and CVE
correlation that **senses risk from evidence**, not from guesswork.

The adjective is "Keen", not "Observant" — that one is taken by the Observant Otter
(chaos-engine). "Keen" covers both keen senses and sharp reasoning, the two criteria the
operator gave when choosing: resourceful and reasoning ("esperto e raciocina") plus finding
or avoiding trouble ("acha ou evita problema").

Live, non-blocking IP caveat: the bare name "platypus" collides with `platyPS` (Microsoft)
and the macOS Platypus app (also taken on PyPI) — mitigated by always using the compound
`keen-platypus`.

## Decision

1. The bestial name is locked as **Keen Platypus**, compound form `keen-platypus` mandatory
   in all repo/artifact naming.
2. The IP caveat above is acknowledged and stays non-blocking while the compound form is
   used consistently.

## Consequences

- **Positive:** No rename churn; the trait→mission mapping is on record for future
  mission-scope decisions.
- **Ongoing:** If a real collision ever forces the issue, it returns here as an amend —
  not as a silent rename.

## References

- `docs/SOUL.md` §"Nome"
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)
