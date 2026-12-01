# ADR 0014 — External egress and consent policy

- **Status:** Accepted
- **Date (UTC):** 2026-09-26
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26). Ratifies the policy;
  the items listed under "Enforced in code today vs policy-only" remain implementation work tracked
  in [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240) and [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) (C4).
- **2026-09-26:** Proposed — full egress/consent policy for [#261](https://github.com/FabioLeitao/keen-platypus-share/issues/261);

  complements [ADR-0012](ADR-0012-model-access-harness-acp.md) Decision 5 (harness boundary and per-run
  consent flag only). Number **0014** follows ADR-0013 [V] `docs/adr/`.

## Context

External model egress is implemented in phased judgment tools (`kp-review-phased`, `kp-issue-triage`,
`kp-validate-phased`) but was spread across Pascal, usage docs, and issue threads ([#212](https://github.com/FabioLeitao/keen-platypus-share/issues/212),
[#215](https://github.com/FabioLeitao/keen-platypus-share/issues/215), [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225)).
Issue [#261](https://github.com/FabioLeitao/keen-platypus-share/issues/261) records the operator approval (2026-09-26)
to freeze policy in this ADR (Accepted 2026-09-26).

Thread [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) comment **2026-09-24 15:59Z** (absorbed
here): local-first is **KP policy**, not a property of any one harness; credential present is not consent;
local failure does not authorize implicit external fallback; the harness must not escalate under KP without
detectable route and receipt; if the harness cannot disable or observe its own fallback, external tier is
**ineligible** on that path until safe integration exists ([#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240),
[#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) conformance rule **C4** — `unobservable` ⇒
ineligible).

**Harness transport boundary:** [ADR-0012](ADR-0012-model-access-harness-acp.md) — no direct LLM HTTP from KP;
ACP/`exec` only. This ADR does **not** repeat that decision; it defines egress **semantics**, consent,
redaction, receipt fields, and eligibility rules the adapter must satisfy.

**Implementation follow-on:** [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240) (F3.2) — proxy /
observable route, provider preferences on external send, payload digest without content.

## Decision

1. **Three policy states (KP semantics).** Every judgment run that may leave the machine is classified as:
   - **`local_only`** — only profiles whose `baseUrl` host is treated as local may be attempted; external

     profiles are skipped without sending payload.

   - **`external_opt_in`** — the operator has authorized external tier for **this run**; external profiles

     may be attempted only after redaction (Decision 3).

   - **`unavailable`** — no authorized external path produced an answer and implicit external fallback is

     forbidden: e.g. every tier was skipped for lack of consent (`external_not_authorized`), or future
     conformance marks the route `unobservable` ([#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C4).

   **Enforced today [V]:** default is `local_only` (`AllowExternal = False` until flag/env). With consent,
   external tiers run under `external_opt_in`. When `Attempted = 0` and only consent skips occurred,
   `RunLadder` sets `Res.ErrMsg := 'external_not_authorized'` and aggregate status
   `external_not_authorized` (`fpc/common/kpreviewphased.pas` ~1799–1808, ~1863–1866, `CtxStatus` ~2025–2026).
   The three state **names** are policy vocabulary; they are not yet a single enum in code [V].

1. **Consent per run and per repository.** External egress requires explicit opt-in **for that invocation**:

   `--allow-external-tier` (`ParsePhasedArgs` ~234–235) or `KP_REVIEW_LADDER_ALLOW_EXTERNAL` when unset on
   the CLI (`SetupLadder` ~2168–2169). **API keys in the environment are not consent** [V]
   `tests/bats/kp_review_phased.bats`, `kp_issue_triage.bats`, `kp_validate_phased.bats`.

   **Per-repository policy:** private (or embargoed) repository content must not leave the machine on
   external tier **by default**; repository-scoped consent and policy files are **policy decisions** aligned
   with [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) and planned in
   [`PLAN_KP_CODE_SECURITY_MISSION.md`](../plans/PLAN_KP_CODE_SECURITY_MISSION.md) M3 — **not enforced in
   code today** [V] (no `OWNER/REPO` gate beyond the per-run flag; `--repo` is path/API validation only,
   `docs/USAGE.md`).

1. **Redaction before any external send; fail closed.** Payload sent to an external profile must pass through

   `kp-redact` (`go/kp-redact`, RE2 patterns in `redact.go`). If `kp-redact` is missing or exits non-zero,
   that tier is skipped and nothing is sent as-is (`RedactForExternal` ~1743–1761, call site ~1813–1820).
   Binary resolution: `LocateGoBinary('kp-redact', 'KP_REDACT_BIN', …)` at tool startup (~2337, ~2691, ~3005).
   Documented in [`docs/USAGE.md`](../USAGE.md) (phased ladder paragraph).

1. **Receipt without payload content.** Each harness attempt logs **how** the call was made, including

   `egress=local` or `egress=external, redigido` appended to the per-tier line (`How := How + '; egress=' + Egress`
   ~1843). Token usage is included when the transport reports it (`TokenNote` ~1636–1644). Profile name
   appears in the tier line (`Shown` / `UsedProfile` ~1846–1848). Model comes from matrix row / `--model`, not
   re-stated on every egress line [V].

   **Label vs observation:** `egress=…` reflects KP’s **classification** of the harness profile (`ProfileIsExternal`
   from `providers list` JSON and `HostIsLocal` on `baseUrl` host ~646–654, ~555+). KP does **not** observe the
   harness’s real network route or the provider that actually served the request [V] — no proxy/C4 integration
   in this worktree ([#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240), [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) H3).
   Payload **digest** on the receipt is **not** implemented today [V] ([#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240) AC).

1. **Eligibility conditioned on an observable route.** External tier may be used on a harness/transport path

   only when KP (or a KP-controlled observation layer) can determine the **effective** destination and record
   it on the receipt without including secrets or payload body. If the path is `unobservable` (e.g. harness
   fallback cannot be disabled or seen), that path is **ineligible** for external tier until H3 proxy, upstream
   patch, or equivalent ([#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C4; [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240)).

   **Enforced today [V]:** partial fail-closed — unknown or unlisted profile is treated as external
   (`ProfileIsExternal` returns `True` when `FindProfile` fails ~650–653); empty profile list logs
   “origem não verificável” when skipping external without consent (~1803–1805). **Not enforced today:**
   independent verification of actual egress vs declared profile.

1. **KP defines semantics; the harness adapter translates.** KP owns the vocabulary in Decision 1 (states,

   consent, redaction, receipt fields, eligibility). The configured harness command (`KP_HARNESS_CMD`, ACP
   helper, profile `baseUrl`) is the **adapter** that maps those rules to concrete CLI/ACP behavior without
   parallel undeclared escalation ([#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) 2026-09-24
   15:59Z). Changing harness must not change consent rules [V] [ADR-0012](ADR-0012-model-access-harness-acp.md).

## Enforced in code today vs policy-only

| Rule                                       | Today [V]                                 | Gap                |
| ---                                        | ---                                       | ---                |
| Per-run external consent flag/env          | Yes — `kpreviewphased.pas`                | —                  |
| Keys ≠ consent                             | Yes — bats                                | —                  |
| Redact-before-external, fail closed        | Yes — `kp-redact` + `RunLadder`           | —                  |
| `external_not_authorized` (no silent skip) | Yes — ~1863–1866, `CtxStatus`             | —                  |
| Receipt `egress=` label                    | Yes — tier log line                       | Not observed route |
| Local vs external from profile `baseUrl`   | Yes — `ProfileIsExternal` / `HostIsLocal` | —                  |
| Per-repo / private-repo default deny       | **No**                                    | #240 / plan M3     |
| Payload digest on receipt                  | **No**                                    | #240 AC            |
| Observable route (C4) / provider verify    | **No**                                    | #251 H3, #240      |

## Consequences

- **Positive:** One policy document for auditors and #225 acceptance; implementers can trace #240 work to

  explicit decisions without re-reading issue threads.

- **Negative / accepted:** Full #240 matrix (key without flag → zero HTTP, digest, provider verification)

  remains future work; until then operators must treat `egress=external, redigido` as **intent**, not proof of
  route.

- **Governance:** Accepting this ADR does not close [#261](https://github.com/FabioLeitao/keen-platypus-share/issues/261)

  or implement [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240); code must still catch up to the
  policy-only rows in **Enforced in code today vs policy-only**.

## Alternatives considered

| Alternative                                                     | Outcome                                                                                                                                                                                            |
| ---                                                             | ---                                                                                                                                                                                                |
| Trust harness/provider fallback without observation             | **Rejected** — [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) 15:59Z, [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C4; external tier ineligible when `unobservable`. |
| Per-run flag only (no per-repo policy)                          | **Rejected as sufficient policy** — [#261](https://github.com/FabioLeitao/keen-platypus-share/issues/261) requires per-repository consent; per-run flag remains necessary but not enough for private repos. |
| Send external without redaction when operator “trusts” the repo | **Rejected** — fail-closed redaction is mandatory for any external profile attempt.                                                                                                                |
| Duplicate ADR-0012 harness/ACP decisions here                   | **Rejected** — cross-reference only.                                                                                                                                                               |
| Rely on issue comments without ADR                              | **Rejected for #261** — policy lived only in code and threads.                                                                                                                                     |

## References

- Issues: [#261](https://github.com/FabioLeitao/keen-platypus-share/issues/261) (this ADR),

  [#225](https://github.com/FabioLeitao/keen-platypus-share/issues/225) (epic; 2026-09-24 15:59Z escalation),
  [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240) (implementation),
  [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) (C4 eligibility).

- Code: `fpc/common/kpreviewphased.pas` (`RunLadder`, `RedactForExternal`, `ProfileIsExternal`,

  `ParsePhasedArgs`, `SetupLadder`); `go/kp-redact/`; `docs/USAGE.md` (phased ladder).

- Plans: [`PLAN_KP_PHASED_HARNESS_MATRIX.md`](../plans/PLAN_KP_PHASED_HARNESS_MATRIX.md),

  [`PLAN_KP_CODE_SECURITY_MISSION.md`](../plans/PLAN_KP_CODE_SECURITY_MISSION.md) (M3 egress).

- Related ADRs: [ADR-0012](ADR-0012-model-access-harness-acp.md) (model access boundary),

  [ADR-0013](ADR-0013-code-security-mission-design.md) (Accepted) Decision 5 (mission-level pointer to egress policy).
