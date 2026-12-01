# ADR 0009 — Mission color taxonomy (blue/purple/red)

- **Status:** Accepted
- **Date (UTC):** 2026-09-17
- **Authors:** Fabio Leitao (Claude Code, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-17:** Proposed — extracted from `docs/SOUL.md`'s pipeline table, which already
  used "Blue-team"/"Purple-team" labels for Stages 1–2 without a formal decision record or
  a reader-facing explanation of the terms.
- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26).
- **2026-10-09:** Amendment — realign colors with industry usage (operator).

## Context

`docs/SOUL.md` §"O pipeline" has labeled Stage 1 (`kp-recon`) as **blue-team** and Stage 2
(`kp-vuln-scan`) as **purple-team** since 2026-09-08 — informally, with no ADR and no
explanation of the terms for a reader unfamiliar with security-industry jargon. Stage 5
(`kp-deep-test`, renamed from "strix-like" — see ADR-0004 Amendment) had no color label at
all.

Separately, issue #185 (white-box `--target` mode for `kp-deep-test`) needs a stable
vocabulary to describe what distinguishes today's live-target mode from a future
source-code mode — both are the same engine (real Strix via subprocess), so the
distinction that matters is **operational posture**, not mechanism.

## Decision

1. **Adopt the standard security-team color taxonomy** as KP's mission-category vocabulary,
   used in documentation and skill descriptions — **never** as a literal artifact/binary
   name (that stays function-first: `kp-recon`, `kp-vuln-scan`, `kp-deep-test`; see ADR-0004
   Amendment for why "strix-like" as a name was the actual problem, not the color
   comparison itself):
   - **Blue** — observes/detects only, never attacks. Stage 1 (`kp-recon`).
   - **Purple** — probes actively for weakness but never exploits it; the collaborative
     middle ground (finds *and* confirms what blue would or wouldn't catch). Stage 2
     (`kp-vuln-scan`).
   - **Red** — attacks for real, attempts genuine exploitation, only reports a finding with
     a working proof-of-concept. Stage 5 (`kp-deep-test`) — the only stage that requires
     explicit target authorization + budget, because it is the only one that actually
     attacks.
2. **Every use of these terms in KP docs must carry (or link to) a plain-language
   definition** for a reader with no security background — the terms are not self-evident
   outside the industry. `docs/SOUL.md` §"O pipeline" carries the canonical legend; other
   docs may link to it rather than repeat it.
3. **Stages 3–4 (CVE lookup, correlation) are not colored** — they are data-lookup and
   judgment steps, not an attack posture; forcing a color onto them would be taxonomy for
   its own sake.
4. Future missions receive a **blue / purple / red** label only when they pass the
   attack-posture test: does it attack with PoC intent (red), probe without exploiting
   (purple), or only observe (blue)? A mission that does not fit any of the three cleanly
   is a signal to re-examine the mission itself, not to invent a new attack-posture color
   by default. **White** and **orange** (Decision 5) describe governance and
   builder-facing remediation; they fail this test, so **no pipeline stage** is colored
   white or orange.
5. **Extended palette: white and orange** — additional mission-category vocabulary for
   documentation and skills (never literal artifact/binary names), each with a plain-language
   definition. Industry sources disagree on team-color nuance; definitions below are marked
   **[S]** where that applies:
   - **White** [S] — governance and oversight in exercise design: rules of engagement,
     authorization, refereeing the exercise. In KP this is the consent, authorization, and
     receipt layer — for example `--allow-external-tier` / ladder egress consent, red-mission
     target authorization plus budget caps, and human-in-the-loop approval. A **role**, not
     an attack posture.
   - **Orange** [S] — carries red/purple findings to builders as training and actionable
     remediation guidance. In KP: developer-audience publication (`kp-publish` with
     `audience=dev`) and advisory pre-PR / PR comments (`kp-code-review`,
     `kp-code-review-pr-comment`). Not probe or exploit.
   Neither white nor orange passes the attack/probe/observe test in Decision 4.
   **Yellow** and **green** (builders; blue+yellow) appear in wider industry vocabulary but
   are **not adopted** in KP — no artifact needs them today; revisit when one does.

## Consequences

- **Positive:** one stable vocabulary for "how aggressive is this mission" across docs,
  issues, and future skill descriptions — readers can predict a mission's authorization
  requirements from its color (red always needs explicit target+budget; blue/purple never
  do).
- **Positive:** issue #185's future white-box mode inherits the **red** label automatically
  (same engine, same PoC-only reporting bar as today's black-box mode) — no new taxonomy
  question when it ships.
- **Risk, mitigated by Decision 2:** color jargon is genuinely non-obvious outside
  security teams — mitigated by requiring the plain-language legend rather than assuming
  the reader already knows the convention.
- **Non-goal:** this ADR does not change any existing mechanism, gate, or test — it is a
  documentation/vocabulary decision layered on stages that already exist and already
  behave this way.

## Amendment (2026-10-09)

Industry usage treats vulnerability scanning as blue-team work. Purple is the collaboration
between red and blue, not "probe without exploit." Decisions 1–5 above stay as the record
of what was accepted on 2026-09-26. What holds after this date:

1. Stage 2 (`kp-vuln-scan`) is **blue**. "Probe without exploit" is not the market definition
   of purple.
2. **Purple** is the red ↔ blue loop: red runs a technique, blue checks whether detection
   caught it, and a miss becomes a detection rule. No pipeline stage is purple today. The
   mission is partial: blue → red is in use (`kp-striker --sast`/`--dast`); red → blue is not
   built ([keen-platypus#423](https://github.com/FabioLeitao/keen-platypus-share/issues/423), builds on
   [keen-platypus#321](https://github.com/FabioLeitao/keen-platypus-share/issues/321) and
   [keen-platypus#320](https://github.com/FabioLeitao/keen-platypus-share/issues/320)).
3. Stage 5 is native `kp-striker` ([keen-platypus#326](https://github.com/FabioLeitao/keen-platypus-share/issues/326),
   [PR #354](https://github.com/FabioLeitao/keen-platypus-share/pull/354)): no Strix subprocess, no
   Docker, no Caido. It stays **red**. The gate exists on the `kp-stage4 --confirm-escalate`
   path (that path passes the scan to `kp-striker` as `--dast`); direct `kp-striker` has no
   gate (use it only on an authorized target; budget `--max-turns`). The earlier "real Strix via subprocess" /
   `kp-deep-test` wording in Context and Decision 1 remains history.
4. The README colors **missions**. Decision 4 still colors **stages** only when they pass
   the observe / probe / attack test. Code review stays **orange** by Decision 5. **White**
   also covers GRC: SARIF → Lynx → Tortoise → scribe-panda is planned
   ([PLAN_KP_SHARED_FINDINGS_SARIF_GRC.md](../plans/PLAN_KP_SHARED_FINDINGS_SARIF_GRC.md)).
   Receipts, consent, and redaction are in use. No pipeline stage is white.
5. The legend in `docs/SOUL.md` and `docs/SOUL.pt_BR.md` (pipeline table: Stage 2
   "Purple-team vuln scan" → "Blue-team vuln scan") and the same table line in
   [ADR-0005](ADR-0005-mechanical-vs-judgment-pipeline.md) follow this amendment.

## References

- `docs/SOUL.md` §"O pipeline" (canonical legend + table)
- ADR-0004 (mission domain; Amendment records the strix-like → deep-test rename)
- ADR-0005 (mechanical vs. judgment split — orthogonal axis to color)
- GitHub [keen-platypus#185](https://github.com/FabioLeitao/keen-platypus-share/issues/185) — white-box
  mode, first consumer of the taxonomy for a mission not yet built
