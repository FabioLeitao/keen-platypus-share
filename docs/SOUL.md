---
title: "Keen Platypus — Soul + Doctrine"
type: bestial-soul
created: 2026-09-08
status: partially-shipped
tags: [data-boar, bestiary, keen-platypus, devsecops, security-recon, soul, doctrine]
---

**Português (Brasil):** [SOUL.pt_BR.md](SOUL.pt_BR.md)

# 🦫 Keen Platypus — Soul + Doctrine

> **Maturity (2026-09-08):** born today, but not empty ideation — five real scripts written and
> tested against real lab hosts (hosts do lab), one complete skill rewritten,
> one cross-session security incident investigated, one real bug found and fixed in the process.
> Repo: `DataBoar/keen-platypus` (formerly `platypus`, renamed — the original mission of that name,
> signal-sensor + deception defender, was preserved intact in
> `DataBoar/platypus-sensor-deception-seed`, not discarded).

## Origin (pt-BR: *Origem*) — the third "friend"

> *"We have the DPO friends, finishing the SRE friends, and now the DevSecOps friend is actually
> being born!"* — operator, 2026-09-03.

Third bestial in the "friend of" family: DPO (Boar/Remora/Ferret/Squirrel/Tortoise, the DSAR pipeline)
· SRE (Carrion Crow, performance post-mortem RCA) ·
now DevSecOps — accompanies people already living in the engineering flow doing integrated security
(PR review, authorized recon, pentest findings), and delivers results to whoever decides on top
(dev, PMO, CISO).

## Name (pt-BR: *Nome*) — why "Keen Platypus"

Trait → function: **electroreception** (senses what is hidden via signal, without looking directly — a
real platypus hunts crab/insect on the river bottom with eyes closed, using only the electric field)
+ **venom only in defense, controlled** (the male spur is used to defend itself,
never to hunt — discipline, not aggression). That maps directly to the mission: recon/pentest
**authorized and never destructive** (skill `security-recon` — "recon only, never exploit" has been a
hard rule since day 1), and CVE correlation that **senses risk from evidence**, not guesswork.

The adjective "Keen" (not "Observant" — that belongs to 🦦 Observant Otter, chaos-engine) covers sharp
sense + sharp reasoning — the two criteria the operator gave when choosing: "smart
and reasons" + "finds or avoids problems".

⚠️ Live IP caveat (non-blocking): the bare name "platypus" collides with `platyPS` (Microsoft) and the
macOS Platypus app, taken on PyPI — mitigated by always using the compound `keen-platypus`.

## Domain (pt-BR: *O domínio*) — one bestial, missions by color, replaceable substrate

Applying the four-criteria heuristic (same one used to decide Herding Vicuna): the color missions
in the [README](../README.md) table (blue recon and vuln scan, blue code and supply chain, orange
code review, red pentest, white governance and GRC, purple red↔blue loop) are not genuinely
different mechanisms at the output stage — they are missions of the SAME bestial, routed by
Herding Vicuna. White’s SARIF → GRC path via scribe-panda is planned. Purple is partial:
blue → red is in use (`kp-striker --sast`/`--dast`); red → blue is not built
(keen-platypus#423 (dev repo issues #423), builds on #321 and #320).
Currently recommended harness: `zero` (Gitlawb), because it is available and validated;
it is not an architectural requirement. KP must keep the mission/skill contract independent of the
harness, so that `dsh` can mature or another client-chosen harness can supply the
session and capabilities without changing doctrine. `dsh` was tested on 2026-09-03 with worse results
(hallucination, empty skill catalog), so it is not the current recommendation.

## Positioning

Keen Platypus is local-first by default, integrated with the bestiary and `data-boar-sdk`, with deterministic
evidence before judgment. It also accepts BYO-LLM via authenticated providers, including paid APIs
such as OpenAI, Anthropic, OpenRouter, and HuggingFace, when client capability or policy
justifies it. It is not "another Strix": it competes on control, auditability, and integration, without
promising the exploration depth of autonomous commercial products. The competitive landscape and evidence
supporting this position are in
[`docs/LESSONS_LEARNED.md`](LESSONS_LEARNED.md).

## Pipeline (pt-BR: *O pipeline*) — five stages, mechanical separated from judgment

Principle inherited from the rest of the ecosystem (kp-recon-export, kp-cve-lookup, Carrion Crow itself):
**mechanical is always deterministic, never left to model judgment.** The LLM only
enters where real reasoning is needed.

| #   | Stage                                   | Type                   | Script/mechanism                                                                 |
| --- | ---                                     | ---                    | ---                                                                              |
| 1   | Blue-team recon                         | deterministic          | `kp-recon <target>` — nmap -sV --open                                            |
| 2   | Blue-team vuln scan                     | deterministic          | `kp-vuln-scan <target>` — whatweb/curl/nikto                                     |
| 3   | CVE lookup                              | deterministic          | `kp-cve-lookup` — real NVD API, cpeName match                                    |
| 4   | Exploitability + mitigation correlation | **LLM, real judgment** | `kp-stage4` emits `kp-finding.v1` from CVE ids already in the inputs; it does not judge exploitability. Judgment stays with the operator and the skill, and never assumes mitigation without proof |
| 4.5 | Validation Agent                        | deterministic + **LLM** | `kp-stage45` — Layer C (`kp-layer-c`, mechanical flags, never a verdict), then Layer A (`kp-layer-a`, one harness pass over the flags); `--layer-c-only` skips the LLM |
| 5   | Red-team deep-test (deep dive)          | **LLM, OPT-IN only**   | never runs by default; the gate is `kp-stage4 --confirm-escalate` (passes the scan to `kp-striker` as `--dast`). Direct `kp-striker` has no gate |

> 🎨 **Color legend (security jargon, explained for non-industry readers):**
> **blue team** = observes and detects, and does not attack (find and report). Vulnerability
> scanning sits here: it looks for known weaknesses and does not exploit them.
> **red team** = attacks for real, simulates an adversary, and proves exploitation.
> **purple team** = the red ↔ blue loop: red runs a technique, blue checks whether detection
> caught it, and a miss becomes a detection rule.
> Here in KP: Stage 1 (`kp-recon`) and Stage 2 (`kp-vuln-scan`) are **blue**. **Purple** is not a
> pipeline stage. The mission is **partial**: blue → red is in use (`kp-striker --sast`/`--dast`);
> red → blue is not built (keen-platypus#423 (dev repo issues #423),
> builds on #321 and #320).
> Stage 5 (`kp-striker`, native phase 1) is **red**. The gate exists on the
> `kp-stage4 --confirm-escalate` path; direct `kp-striker` has no gate (use it only on an
> authorized target; budget `--max-turns`). It does not run Strix,
> Docker, or Caido. See [ADR-0009](adr/ADR-0009-mission-color-taxonomy.md) Amendment (2026-10-09).
> **white** = governance, authorization, and GRC (exercise rules, consent, HITL, and the report
> path — in KP: consent/receipt/redaction layer, including red-mission opt-in with budget and
> `--allow-external-tier` on the review ladder; SARIF → Lynx → Tortoise → scribe-panda is planned);
> **orange** = brings findings to whoever builds the
> software (training and actionable remediation — in KP: `kp-publish` with dev audience and advisory
> code-review/PR comments). No pipeline stage is **white**, **orange**, or **purple**.
> **yellow** and **green** exist in broader jargon but are **not**
> adopted in KP for now.

**Where 4.5 fits:** the five stages stay five. `kp-stage45` is a check on the Stage 4 output
([ADR-0006](adr/ADR-0006-validation-agent-stage-4-5.md)), to run before the opt-in Stage 5. It has
no team color: it reads findings and does not touch the target. The order is procedure, not a
lock: `kp-stage4 --confirm-escalate` does not check that `kp-stage45` ran.

**2026-09-08 — handoff 1→2 became deliberately deterministic**, taken out of the LLM: v1 of
`kp-vuln-scan` always hit fixed port 80; real recon found web on 8088/8089/3000
(none is 80). Fixed: `kp-vuln-scan` reads `kp-recon` output (file or stdin —
works as a real Unix pipe, `kp-recon <target> | kp-vuln-scan <target>`), extracts
open port with grep, tries curl on ALL (cheap, bounded), only runs nikto where curl confirmed
real HTTP/HTTPS. Handoff 2→3→4 stays manual/LLM — that is real judgment (which CVE
matters, is it exploitable, is it mitigated), not data that only needs copying.

### Decision: tool-call at stage 4 and precondition for stage 5

Stage 4 does not need a model with native tool-call. By construction, all real tool-calling
already happens earlier, in the deterministic wrappers `kp-recon`, `kp-vuln-scan`, and `kp-cve-lookup`; the
model receives text/JSON with collected evidence and only reasons about exploitability and
mitigation. A small local model's tool-call limitation does not affect this stage, and adding
a relay now would only introduce complexity without covering an existing need.

Stage 5 remains ROADMAP and cannot assume this decision as permanent. If a future design
requires the LLM to trigger a new action — for example, an additional NVD query or a `curl`
to test a hypothesis — the precondition is to revisit the `/model` relay technique validated on
`zero` (or an equivalent validated one), before implementing execution. Until that precondition is
met, stage 5 should keep reasoning only over evidence already collected by stages
1–4.

### Precondition: narration only follows real tool-call

If stage 5 ever delegates work to subagents or triggers auxiliary tasks, narration
must reflect real execution: never claim it "started" or "launched" a task unless the
corresponding tool-call appears in the same response. Without that verifiable event, record the action
as planned or not started — never as completed. Today KP does not delegate to subagents; this is
a precondition for any future design of that capability.

## Praise and correlation (pt-BR: *Elogio e correlação*) — the anti-hallucination doctrine

- **Never fabricate CVE, exploit, or mitigation.** `kp-cve-lookup` returns zero = zero is the

  finding, not a reason to invent. Mitigation is only stated with real evidence (e.g. "scan run from
  inside the LAN, exposure is already LAN-only" is evidence; "probably has a firewall" is not).

- **Degrade LOUD.** If something could not be determined, that GOES in the report as a finding — same

  chain-honesty principle as Carrion Crow ("to the extent of data quality").

- **deep-test is never cold-start.** When opt-in, it already arrives loaded with stages 1–4 complete —

  reduces hallucination surface because it reasons over evidence already collected, not discovering from
  zero as real Strix would.

## Real lessons from launch day (not theory — incident + bug, both documented)

**Investigated incident (not hypothetical):** real METATRON (separate Python CLI, not just the
`metatron-qwen` model) already attacked an unsolicited IP in a prior
session (2026-09-04) — request was to measure one lab host, but it also reached a second, unrequested internal IP
(unreachable, real impact zero). Root cause reconstructed by a lab host: parsing `[TOOL: ...]` tags
in free-text LLM response, allowlist only checked binary NAME, never the
target ARGUMENT per call — one response could embed several tags aiming at different targets.
Already fixed in their fork (PR #34). **Keen Platypus avoids this bug class by construction**:
scripts accept only one positional argument, never parse free-text tags.

**Real bug found and fixed the same day:** `kp-vuln-scan` used `grep | cut` without guard
— under `set -e`+`pipefail`, "zero open ports" (grep no match, exit 1) aborted the entire script
instead of falling back to default ports. Fixed with explicit `|| true`, tested on both
paths (fallback without prior recon; real pipe with prior recon, against a lab host — even found a
Caddy proxy in front of nginx that earlier scans that day had missed, via header
`Via: 1.1 Caddy` that nikto flagged as possible WAF/load-balancer).

## Reuse, not fork — the "inherit the spirit" bar

No line of METATRON code was copied — only the pattern (`run_default_recon()`: deterministic
wrapper calls the tool, LLM evaluates afterward). Same bar already applied to Herding Vicuna over
Strix: **inherit the pattern, not the code.** SARIF (Strix already emits) confirmed as output format
for findings, wrapped in `data-boar-sdk` convention (`contract_version`/`kind`/
`findings` — the SDK was never PII-only, neither is Boar; new schema, sibling of PII ones, not a
parallel envelope) — design pending, not yet committed (Claude does not write to the SDK).

In the greptile-like mission, `kp-code-review` inherited the design from DSH's real skill:
ruff/bandit/shellcheck/zizmor/semgrep, deterministic first, judgment after, output
`FILE:LINE | summary | scenario`. The DSH environment failed due to empty skill catalog; KP
inherited the pattern, not the environment. Supervision mechanisms, write/edit pendency, and the origin
of the "always an issue" doctrine are in [`docs/OPERATOR_PLAYBOOK.md`](OPERATOR_PLAYBOOK.md).

## SHIPPED vs ROADMAP (honest demarcation, anti-overclaim)

- ✅ **SHIPPED, tested against real host:** `kp-recon`, `kp-vuln-scan` (with deterministic

  port handoff), `kp-recon-export`, `kp-cve-lookup`, `kp-code-review`, skill
  `security-recon` rewritten with all five stages, skill `deep-test` (stage 5, opt-in,
  inspired by Strix hypothesis→evidence→PoC flow, real engine via subprocess — see
  `skills/deep-test/SKILL.md` and `bin/kp-deep-test`).

- 🔭 **ROADMAP, designed but not built:** SARIF+SDK envelope schema — design

  confirmed, no commit; multi-audience publication (dev/PMO/CISO) + cross-platform PR/issue
  comment (gh/glab/bitbucket) — repo issue #4, nothing built yet.

- 🧠 **Head only:** real integration with `herding-vicuna` for persona routing (today the three

  missions exist as separate skills, not formally routed yet).

Context references: local bestiary plan, "bestiary as Unix pipeline" doctrine,
Herding Vicuna, Carrion Crow, the original DevSecOps friend proposal, and the
`zero` harness security report. The operational content of this doctrine is versioned in this repo;
context documents remain in the operator vault.
