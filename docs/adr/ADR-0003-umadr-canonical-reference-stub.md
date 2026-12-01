# ADR 0003 — UMADR canonical reference stub

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — satellite reference to Data Boar canonical UMADR regency (#60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.

## Context

Architecture Decision Records in the Data Boar ecosystem share a **Unified MADR (UMADR)** house
rule: four-digit filenames, English-only ADR bodies, status taxonomy, genesis OPSEC, and rebrand
discipline. The **full** regency lives in the public **data-boar** repository; satellite repos
MUST NOT duplicate the entire constitution.

Two earlier satellite stubs (`maestro/ADR-0006`, `homing-robin/ADR-0002`) referenced only the
core house-rule/metadata/rigor triad (0000/0045/0079) and omitted the **orthogonal priority axes**
contract (0055/0061) — a real gap: without it, an agent working in this repo has no way to know
an H/U/A/P/G/S/M priority scheme exists beyond whatever local convention it invents. This omission
already caused rework elsewhere (`maestro#38`: issues triaged with only the P axis, requiring
retro-triage of 6 issues). This stub includes all five from the start, using the most complete
template in production (`stealthy-stoat/ADR-0006`).

## Decision

1. **Canonical UMADR regency** for this ecosystem is:
   - **[data-boar ADR 0000](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0000-project-origin-and-adr-baseline.md)** — ecosystem house rule
   - **[data-boar ADR 0045](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0045-adr-metadata-and-format-standardization.md)** — metadata constitution
   - **[data-boar ADR 0079](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0079-ecosystem-engineering-rigor-canon.md)** — global HITL rigor canon for satellites
   - **[data-boar ADR 0055](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0055-orthogonal-priority-axes-anti-collision-contract.md)** — orthogonal priority axes (H/U/A/P/G/S/M) anti-collision contract
   - **[data-boar ADR 0061](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0061-u-axis-issue-suborder-and-cross-milestone-gate.md)** — U-axis issue sub-order and cross-milestone gate
   - **[data-boar ADR 0092 (proposed, tracked in data-boar#1927)](https://github.com/DataBoar/data-boar/issues/1927)** — PR batching is ecosystem law; agent dispatch must not fragment themed work into one-PR-per-issue
2. This file is a **reference stub only** — link and comply; do not paste the full manifesto here.
3. New ADRs in this repo use **four-digit** names (`ADR-NNNN-kebab-synopsis.md`), **English** body
   text, and UMADR status values (**Proposed** until operator ratification).
4. **Scope note on axis labels:** ADR-0055 formalizes the textual `[P·G·U]` title notation; it does
   **not** (yet) mandate real GitHub labels for the axes — that is being decided separately in
   [`data-boar#1562`](https://github.com/DataBoar/data-boar/issues/1562). Do not create axis
   labels here ahead of that decision.

## Consequences

- **Positive:** Single auditable mother governance on GitHub; Keen Platypus stays thin. Future
  issue triage in this repo has access to the full orthogonal priority scheme from day one,
  avoiding the `maestro#38`-class rework.
- **Ongoing:** When data-boar ADR-0000/0045/0079/0055/0061 amend, update links if URLs change;
  substance follows the canonical repo.

## References

- [data-boar ADR 0000 — Project origin and UMADR ecosystem regency](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0000-project-origin-and-adr-baseline.md)
- [data-boar ADR 0045 — ADR metadata and format standardization](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0045-adr-metadata-and-format-standardization.md)
- [data-boar ADR 0079 — Ecosystem engineering rigor canon](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0079-ecosystem-engineering-rigor-canon.md)
- [data-boar ADR 0055 — Orthogonal priority axes anti-collision contract](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0055-orthogonal-priority-axes-anti-collision-contract.md)
- [data-boar ADR 0061 — U-axis issue suborder and cross-milestone gate](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0061-u-axis-issue-suborder-and-cross-milestone-gate.md)
- [data-boar ADR 0092 (proposed, tracked in data-boar#1927) — PR batching is ecosystem law](https://github.com/DataBoar/data-boar/issues/1927)
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)
