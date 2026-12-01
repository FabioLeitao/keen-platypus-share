# ADR 0000 — Genesis and repository origin

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — foundation/onboarding set for keen-platypus (issue #60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.

## Context

Keen Platypus is the third "amiga de" bestial of the family: DPO first (Boar/Remora/Ferret/
Squirrel/Tortoise, the DSAR pipeline), then SRE (Carrion Crow, performance post-mortem RCA),
and now DevSecOps — born 2026-09-03 in the operator's words:

> *"Temos as amigas do DPO, terminando as amigas do SRE, e agora nascendo de fato a amiga do
> DevSecOps!"* — operator, 2026-09-03.

It follows people who already live inside the engineering flow, doing integrated security
(PR review, authorized recon, pentest findings), and hands the result to whoever decides on
top of it (dev, PMO, CISO).

The repository was renamed from `platypus` to `keen-platypus` on 2026-09-08. The original
mission of that name (signal-sensor plus deception-defender) was preserved intact in
`DataBoar/platypus-sensor-deception-seed` — not discarded. Source: `docs/SOUL.md` §"Origem".

## Decision

1. `DataBoar/keen-platypus` is the canonical home of the third "amiga" (DevSecOps) bestial,
   born 2026-09-03.
2. The `platypus` → `keen-platypus` rename (2026-09-08) is final; the original
   sensor/deception mission lives on separately in
   `DataBoar/platypus-sensor-deception-seed` and is out of scope here.

## Consequences

- **Positive:** Origin, date, and rename lineage are auditable from day one; no future
  confusion between the DevSecOps bestial and the preserved sensor/deception seed.
- **Ongoing:** Doctrine source of truth remains `docs/SOUL.md`; this ADR records the
  origin decision only.

## References

- `docs/SOUL.md` §"Origem"
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)
