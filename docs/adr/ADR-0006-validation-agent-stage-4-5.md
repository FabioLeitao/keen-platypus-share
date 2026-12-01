# ADR 0006 — Validation Agent as stage 4.5 (A+C routed)

- **Status:** Accepted
- **Date (UTC):** 2026-09-10
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-10:** Accepted — architecture ratified after operator decision on spike results
  (issue #8, 2026-09-10). Model choice for Layer A remains **open** (see Ongoing).
- **2026-09-14:** Amended, kept as scar per operator directive (not a footnote). Root cause and
  every agent violation recorded verbatim, same discipline as data-boar ADR-0080:
  1. This ADR's "Operator decision (2026-09-10)" line, and the two result tables (timings,
     verdicts) it carried, traced to a single GitHub comment thread (keen-platypus#8, comments
     2026-09-10T11:39:28Z and 13:49:27Z) with **no durable artifact** — the comment itself
     admits the spike code lived in `/tmp`, never committed; no log, no saved session, no
     script in this repo. The operator stated directly he never made that decision. T14
     (a peer session) independently verified the same primary source and reached the same
     conclusion.
  2. **Agent violation 1:** treated that single, unverifiable, self-narrated comment as
     established fact and built new work (a coordination message, a PR) on top of it, without
     checking for a durable artifact first.
  3. **Agent violation 2:** on correcting violation 1, invented a non-canonical `Status` value
     (`⚠️ DISPUTED`) not in the UMADR enum (data-boar ADR-0045: Accepted / Proposed / Deferred /
     Rejected / Deprecated / Obsolete / Quarantined / Reserved / Superseded / Duplicate).
  4. **Agent violation 3:** on catching violation 2, unilaterally picked a different enum value
     (`Quarantined`) and wrote it into the `Status` field — still an agent transitioning ADR
     status on its own authority. Status transitions are the **operator's** decision (UMADR
     "U = Human-in-the-Loop"); an agent may amend content and record facts in Status history,
     never set the top-level `Status` field itself.
  5. **Agent violation 4:** the "ADR-0078 permits benchmark data when the artifact is pinned"
     reasoning used while fixing this ADR was itself a rationalization — citing a real flagship
     ADR's *content* as if it were the *rule*, instead of reading what the governing UMADR
     documents (data-boar ADR-0000 §Sections; `PLAN_ADR_GOVERNANCE_LIFECYCLE.md`, "UMADR
     manifesto": "the ADR body stays concise... a constitution, not an essay") actually
     prescribe. No exception for pinned artifacts exists in this repo's governing text.
  6. **Correction applied:** the two result tables are removed (test data belongs in
     keen-platypus#8, a spike doc, or a benchmark log — referenced, never written in as prose).
     `Status` is restored to **Accepted** (its value before any agent touched it today) —
     status transition, if any is warranted, is the operator's call, not recorded here by an
     agent. See keen-platypus#8 for the full primary-source correction record.
- **2026-09-15:** Implementation gate in Consequences cleared by issue #115 (`bin/kp-layer-c`,
  `bin/kp-layer-a`, `bin/kp-stage45`, skill step, hermetic bats). Top-level **Status** stays
  **Accepted**. Live Layer A LLM triangulation remains issue #8.
- **2026-09-15:** Issue #137 — Layer A and `kp-stage45` orchestration moved from bash to FPC
  (`kplayera`, `kpstage45`, unique `kpharnessinvoke`). Layer C remains Go. Status stays Accepted.

## Context

Issue [#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8) asked whether Keen Platypus
needs an explicit Validation Agent role (inspired by MAPTA's separation of reasoning vs proof),
or whether reinforcing stage 4 alone is enough.

A spike compared two options: an independent LLM second pass on flagged conclusions only
("Layer A"), against a deterministic evidence/scope checklist that flags items needing judgment
without ever verdicting itself ("Layer C"). Test case and result detail: see
[keen-platypus#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8) — no durable artifact,
do not cite specific numbers from it (see Status history).

This ADR ratifies **architecture only**. Implementation in `skills/security-recon/SKILL.md`,
scripts, and envelope flow is **explicitly deferred** to a separate issue/PR.

## Decision

1. **Insert stage 4.5** between stage 4 (exploitability + mitigation correlation) and stage 5
   (strix-like, opt-in). Stages 1–3 and 4 numbering and semantics are unchanged.

2. **Layer C (mechanical, mandatory on every stage-4 finding):**
   - Runs on **all** findings from stage 4.
   - **Zero LLM** — a deterministic checklist, not a model call.
   - **Does not verdict** — only **flags** findings that need judgment (e.g. technology implied
     in the finding does not match a sibling whatweb fingerprint; missing verbatim evidence;
     scope/tool invariants).
   - Output: pass, or flag with reason code(s) for Layer A routing.

3. **Layer A (LLM, routed only):**
   - Runs **only** on findings **flagged by Layer C**, never on the full finding set.
   - **Required configuration** for the validation pass:
     - `think=false`.
     - **Loose output format** + **mechanical post-check** of verdict shape (do not require
       rigid inline format in the prompt).
     - **Explicit anti-confirmation-bias instruction** (e.g. *what evidence would make this a
       false positive?* — must be answered from cited lines, not invented access claims).
   - Rationale for this specific configuration has no durable artifact backing it (see Status
     history) — treat these three requirements as a proposal to re-validate, not a proven-safe
     default, until re-tested with a durable artifact.

4. **Rejected for now:** running Layer A on every finding (cost); replacing stage 4 with a
   single combined prompt (loses separation of correlation vs validation); resequencing stages
   1–4.

## Ongoing (does not block this Accepted architecture)

The **validator model choice remains open**. Model comparison, hardware comparison, and prompt
tuning are all open questions — see [keen-platypus#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8)
for the current state of that investigation rather than a table here.

**Issue #8 stays open** until validator model (and supporting prompt/hardware evidence, backed
by a durable artifact) is resolved. Future Herding Vicuna routing may arbitrate model + time
budget per validation task; that is out of scope for this ADR.

## Consequences

- **Positive:** Separation of correlation (4) vs validation (4.5) matches MAPTA-style "second
  opinion"; Layer C bounds LLM cost and scopes Layer A to ambiguous findings only; mechanical
  flags are auditable and regex-tunable (ADR-0005 discipline preserved for stages 1–3).
- **Negative / accepted:** Stage 4.5 adds latency on flagged items; Layer A can still confirm
  FPs or fabricate until model + prompt are proven — architecture does not guarantee correctness.
- **Implementation:** Stage 4.5 shipped in issue #115 (scripts + skill + bats) and #137
  (Layer A + orchestrator in FPC). Go Layer C (`go/kp-layer-c/`, RE2, zero LLM, flags only).
  Layer A via the real harness; unique argv assembly is `fpc/common/kpharnessinvoke.pas`
  (`KP_HARNESS_CMD` / `KP_HARNESS_EXEC_SUBCOMMAND`; `scripts/lib/kp-harness-invoke.sh` is the
  env-contract stub, not a second assembler). Orchestrator `bin/kp-stage45`. Skill step in
  `skills/security-recon/SKILL.md`. Live LLM on Layer A stays operator triangulation (#8).
  This ADR remains the architecture record.

## Amendment (2026-09-17)

The name "strix-like" (used throughout this ADR for the Stage 5 mission/skill) has been
renamed to **"deep-test"** — matching the wrapper binary name (`bin/kp-deep-test`) that already
existed under that name. "Strix" is a third-party product (github.com/usestrix/strix); naming
KP's own skill/artifact after it read as claiming the brand, which was never the intent —
inspiration and comparison in prose remain fine and are used throughout KP's docs. This
amendment does not change any decision recorded above, only the artifact's name going forward.
See `skills/deep-test/SKILL.md` (renamed from `skills/strix-like/`).

## References

- GitHub [keen-platypus#8](https://github.com/FabioLeitao/keen-platypus-share/issues/8) — spike detail,
  test results, and the 2026-09-14 dispute/correction comment. Source of truth for numbers, not
  this ADR.
- [ADR-0005](ADR-0005-mechanical-vs-judgment-pipeline.md) — mechanical vs judgment baseline;
  amended to list stage 4.5
- MAPTA (arXiv 2508.20816) — Coordinator / Sandbox / Validation Agent roles (inspiration only)
