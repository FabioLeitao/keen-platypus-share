# ADR 0005 — Mechanical vs judgment pipeline

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Proposed — KP-specific fact set extracted from `docs/SOUL.md` (issue #60).
- **2026-09-10:** Accepted — revisado e aceito pelo operador (Fabio Leitao), lote de aceite das ADRs fundacionais.
- **2026-10-09:** Stage 2 row relabeled Blue-team vuln scan, per [ADR-0009](ADR-0009-mission-color-taxonomy.md) Amendment (2026-10-09). The mechanical/judgment split is unchanged.

## Context

Principle inherited from the rest of the ecosystem (kp-recon-export, kp-cve-lookup, Carrion
Crow itself): **mechanical work is always deterministic — never left to model judgment.**
The LLM only enters where real reasoning is needed. Source: `docs/SOUL.md` §"O pipeline".

| # | Stage | Type | Script/mechanism |
|---|---|---|---|
| 1 | Blue-team recon | deterministic | `kp-recon <target>` — nmap -sV --open |
| 2 | Blue-team vuln scan | deterministic | `kp-vuln-scan <target>` — whatweb/curl/nikto |
| 3 | CVE lookup | deterministic | `kp-cve-lookup` — real NVD API, cpeName match |
| 4 | Exploitability+mitigation correlation | **LLM, real judgment** | no script — reasoning over real evidence, never assumes mitigation without proof |
| 4.5 | Validation Agent (A+C routed) | **C: deterministic flags; A: LLM on flagged only** | Layer C on all stage-4 findings (~0 LLM); Layer A only on C-flags, `think=false`, loose format + mechanical shape check, anti-confirmation-bias prompt — see [ADR-0006](ADR-0006-validation-agent-stage-4-5.md) |
| 5 | Strix-like (deep dive) | **LLM, OPT-IN only** | never runs by default; must be asked for by name |

Stage 2's color follows [ADR-0009](ADR-0009-mission-color-taxonomy.md) Amendment (2026-10-09): vulnerability scanning is blue. Purple is the red ↔ blue loop and is not a stage.

Supporting fact (2026-09-08): the stage 1→2 handoff was made deterministic on purpose,
taken away from the LLM — v1 of `kp-vuln-scan` always hit fixed port 80 while real recon
found web on 8088/8089/3000. Fixed: `kp-vuln-scan` reads `kp-recon` output (file or stdin,
works as a real Unix pipe), extracts open ports, tries curl on ALL of them, and only runs
nikto where curl confirmed real HTTP/HTTPS. Handoff 2→3→4 stays manual/LLM — that is real
judgment (which CVE matters, is it exploitable, is it mitigated), not data that just needs
copying.

Explicitly NOT decided here (out of scope, no ADR until real ground exists): an SDK
orchestration wrapper in any language, and the SARIF+SDK finding envelope (design
confirmed, uncommitted).

## Decision

1. Stages 1–3 stay deterministic scripts; stage 4 is LLM judgment over collected evidence
   (mitigation affirmed only with real evidence); **stage 4.5** adds deterministic Layer C plus
   routed Layer A validation on flagged findings only ([ADR-0006](ADR-0006-validation-agent-stage-4-5.md));
   stage 5 is LLM opt-in by name only.
2. No orchestration-wrapper language and no finding-envelope format are decided by this ADR.

## Consequences

- **Positive:** Hallucination surface stays bounded — the model reasons over evidence the
  deterministic stages already collected (strix-like is never cold-start when opted in).
- **Ongoing:** Stage 4.5 architecture is Accepted in ADR-0006; **validator model choice** and
  pipeline/skill implementation remain open (issue #8). Any future stage-5 action beyond
  reasoning over collected evidence (e.g. firing new tool calls) must revisit this ADR first;
  the SOUL.md preconditions (relay technique, narration-only-with-real-tool-call) apply.

## Amendment (2026-09-17)

The name "strix-like" (used throughout this ADR for the Stage 5 mission/skill) has been
renamed to **"deep-test"** — matching the wrapper binary name (`bin/kp-deep-test`) that already
existed under that name. "Strix" is a third-party product (github.com/usestrix/strix); naming
KP's own skill/artifact after it read as claiming the brand, which was never the intent —
inspiration and comparison in prose remain fine and are used throughout KP's docs. This
amendment does not change any decision recorded above, only the artifact's name going forward.
See `skills/deep-test/SKILL.md` (renamed from `skills/strix-like/`).

## References

- `docs/SOUL.md` §"O pipeline", §"Elogio e correlação"
- GitHub [keen-platypus#60](https://github.com/FabioLeitao/keen-platypus-share/issues/60)
- [ADR-0006](ADR-0006-validation-agent-stage-4-5.md) — Validation Agent stage 4.5 (issue #8)
