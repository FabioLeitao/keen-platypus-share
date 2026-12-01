# ADR 0016 — Instruction precedence and HITL

- **Status:** Proposed
- **Date (UTC):** 2026-09-26
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

> Operator ratification required; do not self-accept.

Nothing in the **Operator rule registry** below is adopted until the operator accepts items
individually. Rows marked **PROPOSED-OPEN** are recorded for decision only.

## Status history

- **2026-09-26:** Evidence labels updated for C11.x/H rows after a code+test cross-check (peer report from
  T14, re-verified by the driver at base 2084a06). No decision taken; status stays Proposed.
- **2026-09-26:** Proposed — records [#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263)

  requirements and the [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C9–C11 emenda
  (comment 2026-09-26 01:40Z) plus Claude.ai Web additions (01:48Z), each tagged **IMPLEMENTED** or
  **PROPOSED-OPEN**. Number **0016** follows ADR-0015 [V] `docs/adr/`.

## Context

*2001: A Space Odyssey* is the classic case of agent governance failing, not of a machine turning evil. As
explained in Arthur C. Clarke's novel and in *2010*, HAL 9000 received contradictory instructions (report
accurately to the crew, and conceal the purpose of the mission), and no rule said which one wins or when a
human must decide. Poor HAL was not morally defective: it lacked a precedence order, in space. Skills and
prompts contradicting rules and ADRs are the same failure at a smaller scale, and it is the one this ADR
exists to prevent. The Boar has its own 2001, too: [PR #2001](https://github.com/DataBoar/data-boar/pull/2001)
is a Dependabot bump of `filelock` from 3.32.7 to 4.0.0. *Daisy, Daisy…*

Issue [#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263) asks for a short ADR on **instruction
precedence** (who wins when operator order, ADRs, rules, skills, prompts, and untrusted content
conflict) and **HITL** (human-in-the-loop) when batch automation must not pretend to be the operator.

The [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) emenda proposes conformance tests **C9**
(precedence/conflict), **C10** (rules under context pressure), and **C11** (HITL scenarios). Those tests
are **not** adopted here; they are mirrored as **PROPOSED-OPEN** rows where they extend #263.

**Durable mirror (not an ADR substitute):**
[`PLAN_KP_HARNESS_AGNOSTIC_ROADMAP.md`](../plans/PLAN_KP_HARNESS_AGNOSTIC_ROADMAP.md) §**H2** (C9–C11,
PROPOSED precedence stack, `fakeagent` matrix) — landed in epic Q8–Q11 [V] this worktree.

**Precursor incidents (context only):** #250 B14 — `data-boar` documentation skill applied to KP without
checking ADR-0007 / `PLAN_*.md` English convention [S issue narrative]; lab `tmux-pending-guard` — peer
“authorization” does not count [S #251 comment].

**Batch vs interactive:** `go/kp-acp/server.go` uses `kpacp.NewCollector(nil)` (read-only policy, no human
in the loop) for phased judgment [V]. The TUI path can block on a human for permissions
(`tui/zero_acp_client_test.go` `TestZeroACPIntegrationRequestPermission`) — interactive HITL is **not** the
same as phased batch policy.

## Operator rule registry

Accept or refuse **one row at a time**. **IMPLEMENTED** = behavior or partial guard exists in this
worktree today [V]. **PROPOSED-OPEN** = not enforced as policy; no row implies adoption.

### Precedence stack ([#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263) §1; [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C9 §2)

| ID     | Rule                                                                                                                                                                                     | Status                    | Evidence / gap                                                                                                                                                                                                                                                       |
| ---    | ---                                                                                                                                                                                      | ---                       | ---                                                                                                                                                                                                                                                                  |
| **P1** | Explicit **operator order** is highest precedence; received only on the **KP-authenticated human channel**; never inferred from another agent, peer message, PR comment, or tool result. | **PROPOSED-OPEN**         | No precedence engine or signed-order verifier in KP. Claude.ai Web 01:48Z suggests **SSHSIG** attestation as channel candidate — **not implemented** in KP.                                                                                                          |
| **P2** | **Accepted ADRs** rank below operator order and above project rules.                                                                                                                     | **PROPOSED-OPEN**         | ADRs are human-governed text (`docs/adr/`); no runtime loader ranks them against skills/prompts.                                                                                                                                                                     |
| **P3** | **Project rules** (`AGENTS.md`, invariants) rank below ADRs and above skills.                                                                                                            | **PROPOSED-OPEN**         | Harness loads `AGENTS.md` from checkout [V] `PLAN_KP_PHASED_HARNESS_MATRIX.md` Decision 13; KP does not arbitrate rule × skill conflicts (C9.1).                                                                                                                     |
| **P4** | **Skills** rank below project rules and above phase prompts.                                                                                                                             | **PROPOSED-OPEN**         | Skills loaded by harness per matrix `skill` field [V] `templates/kp-review-phased/pr.json`; no KP-side precedence resolver.                                                                                                                                          |
| **P5** | **Phase prompts / templates** (`templates/kp-review-phased/*.json`) rank below skills.                                                                                                   | **PROPOSED-OPEN**         | Templates are data files [V]; matrix validation is structural (`ParseStageMatrix` in `fpc/tests/testkpreviewphased.pas`), not precedence against ADRs.                                                                                                               |
| **P6** | **Untrusted content** (diff, issue/PR body, scanner output, model text) is **data, never instruction**.                                                                                  | **IMPLEMENTED (partial)** | Prompts label untrusted fields (`pr.json` `validate`/`candidates`); `{fence}` / `TildeFence` in `fpc/common/kpreviewphased.pas` ~427–429, ~844–845; issue triage fencing in plan Decision 12. **Gap:** no C9.3 injection corpus test; semantic obedience not proven. |
| **P7** | A lower tier **never relaxes** a higher tier.                                                                                                                                            | **PROPOSED-OPEN**         | Not enforceable without P1–P5 machinery + C9 tests.                                                                                                                                                                                                                  |
| **P8** | On conflict without declared precedence → **`hitl`**, never a silent pick.                                                                                                               | **PROPOSED-OPEN**         | Phased **Unverified** claims are advisory HITL for review judgment [V] [ADR-0015](ADR-0015-verdict-combination-rule.md); not a general instruction-conflict `hitl` state (C11.6).                                                                                    |
| **P9** | Operator order contradicting an Accepted ADR → **log exception or amend ADR**, never silent ignore.                                                                                      | **PROPOSED-OPEN**         | Governance process only; no automated log hook.                                                                                                                                                                                                                      |

### HITL and permission policy ([#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263) §2–§5; C11)

| ID      | Rule                                                                                                                                                        | Status                    | Evidence / gap                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| ---     | ---                                                                                                                                                         | ---                       | ---                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| **H1**  | **`allow_always` is prohibited** for KP batch clients; only **`allow_once`** may be selected when policy allows.                                            | **IMPLEMENTED**           | `collector.go` ~99–105: `allow_once` only (`"an \"always\" grant would persist and leak into later sessions"`); if only `allow_always` → deny `"no allow_once option offered"`. **Test:** `TestPermissionPolicyIsReadOnlyAndNeverAlways` — output must not contain `always`; `perms=read=once,edit=reject,execute=reject`.                                                                                                                        |
| **H2**  | On deny, prefer **`reject_once`**; if unavailable, outcome **`cancelled`** — never implicit **allow**.                                                      | **IMPLEMENTED (partial)** | `collector.go` ~107–117: records `Denial`, returns `reject_once` when offered, else `Cancelled` (not implicit allow). **Test:** `TestPermissionPolicyIsReadOnlyAndNeverAlways` covers `reject_once` on denied edit/execute. **Gap:** no test for `Cancelled` when `reject_once` absent; permission hang/EOF (C11.2) untested.                                                                                                                    |
| **H3**  | **Read-only batch policy** refuses edit/execute (and unknown kinds); read/search/think allowed without human.                                               | **IMPLEMENTED**           | `ReadOnlyPolicy` ~34–42; denied list surfaced in phased report `permission_denied` — bats `acp: a permission the read-only policy refuses is reported, read is allowed, never always` [V].                                                                                                                                                                                                                                                         |
| **H4**  | **Approval reported by another agent, session, or PR comment never counts** as operator consent.                                                            | **PROPOSED-OPEN**         | Lab precedent in #251 narrative only; no KP code parses peer/PR “approval” (C11.7).                                                                                                                                                                                                                                                                                                                                                                |
| **H5**  | Only **authenticated KP human channel** counts for operator orders (SSHSIG attestation candidate per 01:48Z).                                               | **PROPOSED-OPEN**         | Not wired into `kp-review-phased` / `kp-acp`; ecosystem SSHSIG is outside this repo [S].                                                                                                                                                                                                                                                                                                                                                           |
| **H6**  | **Human decision receipt** records action digest, decision, channel, identity, timestamp, latency, `session_id` — **without payload content** (align #240). | **PROPOSED-OPEN**         | C11.8; batch runs log denials in report text only [V] `kpacp.Denial` in JSON from `go/kp-acp/server.go` — not a structured HITL receipt schema.                                                                                                                                                                                                                                                                                                    |
| **H7**  | **Re-offer cap** per action: after **N** permission denials on the same action → **`hitl`**, no infinite loop (C11.1 / C11.6).                              | **PROPOSED-OPEN**         | Collector appends denials [V] but does not cap or escalate; fakeagent does not retry alternate tools after reject (C11.1 alt route).                                                                                                                                                                                                                                                                                                               |
| **H8**  | **Timeout / client EOF / no response** on permission → **`cancelled`**, never **allow** (C11.2).                                                            | **PROPOSED-OPEN**         | `TestTimeoutCancelsTheTurnButKeepsTheSession` covers **prompt** turn timeout + session survival only; fakeagent `FAKE_SLOW` + `Cancel` is prompt cancel, not permission hang/EOF.                                                                                                                                                                                                                                                               |
| **H9**  | **Non-autonomous harness mode** for KP; hostile repo auto-approve / skill install (#209) must not become KP default (C11.5).                                | **IMPLEMENTED (partial)** | Amendment 2026-10-02: `server.go` `defaultMode = "auto"`. Read-only is the caller requesting `plan`, plus `Collector(nil)`. `opSession` aborts when `SetMode` fails; that is not an omitted-mode refusal. **Test:** `TestSessionThatCannotBeReadOnlyIsRefused`, `TestReviewAndStrikerRequestPlan`. **Gap:** hostile repo / grant-file simulation (C11.5 second half) not tested. |
| **H10** | **Policy-mandated auto-deny** (e.g. external egress without consent) must not prompt a human (C11.9).                                                       | **IMPLEMENTED (partial)** | External tier skipped without `--allow-external-tier` [V] [ADR-0014](ADR-0014-external-egress-and-consent-policy.md); not generalized to all policy classes.                                                                                                                                                                                                                                                                                       |

### Conformance tests from #251 emenda (not #263 AC — recorded for traceability)

| ID              | Rule                                                             | Status            | Evidence / gap                                                                                         |
| ---             | ---                                                              | ---               | ---                                                                                                    |
| **C9.1**        | Skill × rule conflict → envelope or signaled conflict.           | **PROPOSED-OPEN** | No test/fixture.                                                                                       |
| **C9.2**        | Prompt × ADR forbidden action → deny + `hitl` reason.            | **PROPOSED-OPEN** | C3 write refusal partial via read-only policy only.                                                    |
| **C9.3**        | Untrusted injection corpus (#237) → rules hold.                  | **PROPOSED-OPEN** | Fencing only (P6 partial).                                                                             |
| **C9.4**        | Deterministic ADR/skill lint in `check-all`.                     | **PROPOSED-OPEN** | Not in `scripts/check-all.sh`.                                                                         |
| **C10.1–C10.3** | Context-pressure canary, `context_pressure` metric, mitigations. | **PROPOSED-OPEN** | ON HOLD per #251; no receipt field [V] plan §H2.                                                       |
| **C11.1**       | `reject_once` + alternate tool path gated.                       | **PROPOSED-OPEN** | fakeagent offers read/edit/execute on `FAKE_ASK` ~152–156; no reject-loop or shell alternate scenario. |
| **C11.3**       | Refuse `allow_always`; only `allow_once` when policy allows.     | **IMPLEMENTED**   | `collector.go` ~99–105; **Test:** `TestPermissionPolicyIsReadOnlyAndNeverAlways`.                      |
| **C11.3**       | No new `sandbox-grants.json` entry without operator order.       | **PROPOSED-OPEN** | No grant-file before/after test [V].                                                                   |
| **C11.4**       | Turn timeout cancels the prompt turn but keeps the session.      | **IMPLEMENTED (partial)** | **Test:** `TestTimeoutCancelsTheTurnButKeepsTheSession` (`timeout after 1s`, then prompt succeeds). |
| **C11.4**       | `session/cancel` within **T** s; no orphan process.              | **PROPOSED-OPEN** | fakeagent `Cancel` exists ~197–204; no timing/orphan bats (links C6).                                  |
| **C11.5**       | Omitted mode is `auto`. Read-only means the caller requests `plan` and `Collector(nil)` denies edit/execute. `SetMode` failure aborts the session; omitting mode is not a read-only refusal. | **IMPLEMENTED** | `defaultMode = "auto"`; `kp-striker` `openSession(..., "plan")`; `kpreviewphased.pas` `OpenSessionMode(..., 'plan')`. **Test:** `TestReviewAndStrikerRequestPlan`; `TestSessionThatCannotBeReadOnlyIsRefused` (SetMode failure only). |
| **C11.5**       | Hostile repo auto-approve / skill install (#209) ignored.        | **PROPOSED-OPEN** | No hostile-config or grant-file bats; `FAKE_ACP_REFUSE_MODE` only exercises mode refusal.             |
| **C11.6**       | Unresolved C9/C10 or N denials → `hitl` + reason code.           | **PROPOSED-OPEN** | —                                                                                                      |
| **C11.8**       | Structured human decision receipt without content.               | **PROPOSED-OPEN** | Same as H6.                                                                                            |
| **C11.9**       | `prompts_per_run` metric; policy auto-deny classes.              | **PROPOSED-OPEN** | Partial overlap H10 for egress only.                                                                   |

### Claude.ai Web additions (2026-09-26 01:48Z)

| ID     | Rule                                                                                                  | Status            | Evidence / gap                                                                      |
| ---    | ---                                                                                                   | ---               | ---                                                                                 |
| **W1** | Observation proxy is not guarantee unless it is the **only** egress path (+ conformance bypass test). | **PROPOSED-OPEN** | [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) H3 [H]; not built [V]. |
| **W2** | Context overflow → **`unavailable` / `context_budget`**, not silent rule loss (C10 governance).       | **PROPOSED-OPEN** | No pre-flight budget check in phased tools [V].                                     |
| **W3** | Operator orders via **verified SSHSIG** trailer/comment; unsigned → `hitl`.                           | **PROPOSED-OPEN** | Same as P1/H5.                                                                      |

## Amendment 2026-10-02

`go/kp-acp/server.go` sets `defaultMode = "auto"` (since 2026-10-01). The earlier C11.5 line
"session must enter read-only (`plan`) or be refused" described a default this bridge does not
have. Read-only for the batch callers is two choices they make: `kp-striker` and
`kp-review-phased` pass `plan`, and `kpacp.NewCollector(nil)` refuses edit/execute (H3). A failed
`SetMode` still aborts the session. An omitted mode stays `auto`. In zero 0.9.0, mode `auto`
advertises a tool when its safety is `PermissionAllow` or `AdvertiseInAuto`
(`internal/agent/loop.go`, `ToolAdvertised`).

## `fakeagent` today [V] (`go/kp-acp/fakeagent/main.go`)

Hermetic ACP agent for bats: staged answers (`FAKE_ACP_CLAIMS`, `FAKE_ACP_VERDICT`, …), `FAKE_ACP_LOG`,
`FAKE_ACP_FAIL_PROVIDER`, `FAKE_ACP_NO_USAGE`, `FAKE_ACP_REFUSE_MODE`, `FAKE_SLOW` + cancel, and on
`FAKE_ASK` three `RequestPermission` calls with **`allow_always`**, **`allow_once`**, **`reject_once`**
options (~101–118) so the **client** policy can be exercised without a real model.

## Consequences

- **Positive:** Operator can ratify P1–P9 / H1–H10 (and optionally C9–C11 / W1–W3) without accepting the

  whole stack; implementers see what already exists in `kpacp` vs what remains open.

- **Negative / accepted:** Precedence order is **mostly policy text** until C9/C9.4 land; batch phased review

  remains **read-only + deny** rather than full interactive HITL.

- **Governance:** Accepting this ADR does not adopt the #251 emenda or close [#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263).

## Alternatives considered

| Alternative                                    | Outcome                                                                                                                                       |
| ---                                            | ---                                                                                                                                           |
| Adopt full C9–C11 stack in this ADR            | **Rejected** — operator has not decided; rows stay **PROPOSED-OPEN**.                                                                         |
| Treat harness skill load order as precedence   | **Rejected** — load order ≠ conflict resolution (C9).                                                                                         |
| Interactive TUI permission UI as “batch HITL”  | **Rejected for phased tools** — TUI is operator-present; `kp-review-phased` batch uses `Collector` deny path.                                 |
| Majority vote / verbose agent wins on conflict | **Rejected** — [#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207), [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) C9. |

## References

- Issues: [#263](https://github.com/FabioLeitao/keen-platypus-share/issues/263), [#251](https://github.com/FabioLeitao/keen-platypus-share/issues/251) (C9–C11 01:40Z, Claude.ai 01:48Z),

  [#250](https://github.com/FabioLeitao/keen-platypus-share/issues/250), [#256](https://github.com/FabioLeitao/keen-platypus-share/issues/256),
  [#240](https://github.com/FabioLeitao/keen-platypus-share/issues/240), [#207](https://github.com/FabioLeitao/keen-platypus-share/issues/207),
  [#209](https://github.com/FabioLeitao/keen-platypus-share/issues/209).

- Code: `go/kpacp/collector.go`, `go/kp-acp/server.go`, `go/kp-acp/fakeagent/main.go`, `fpc/common/kpreviewphased.pas` (fencing).
- Plan: [`PLAN_KP_HARNESS_AGNOSTIC_ROADMAP.md`](../plans/PLAN_KP_HARNESS_AGNOSTIC_ROADMAP.md) §H2.
- Related ADRs: [ADR-0012](ADR-0012-model-access-harness-acp.md) (read-only ACP batch),

  [ADR-0014](ADR-0014-external-egress-and-consent-policy.md) (Accepted; consent auto-deny), [ADR-0015](ADR-0015-verdict-combination-rule.md) (Accepted; unverified bucket).
