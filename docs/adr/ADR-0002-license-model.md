# ADR 0002 — License model

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — foundation/onboarding set for keen-platypus (issue #60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.
  Formal ratification of the licensing decision itself still requires an explicit
  operator decision; this ADR does not ratify anything.

## Context

Model: identical to `maestro/ADR-0004`. Keen Platypus is **private** — no OSS license
applied. The final license model is not yet defined.

## Decision (provisional)

Until ratification: **proprietary / all-rights-reserved**. Options to evaluate:
closed proprietary · commercial source-available · dual.

## Consequences

- Repository stays **private**; no OSS license applied.
- Default-to-private as a hard line: nothing strategic/commercial leaks to the public.
  **Never cite sensitive commercial/strategic terms in any public artifact.**
- Final decision = operator.

## References

- [maestro ADR-0004 — license model](https://github.com/DataBoar/maestro/blob/main/docs/adr/ADR-0004-license-model.md)
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)

## Amendment (2026-12-01, public mirror)

This ADR describes the **private development repository**, which stays private. The public mirror `FabioLeitao/keen-platypus-share` is published under **Apache-2.0** (see `LICENSE` and `NOTICE`). The "private, no OSS license" statements above apply to the development repository, not to the mirror.
