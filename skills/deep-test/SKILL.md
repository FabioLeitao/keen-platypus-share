---
name: deep-test
description: Opt-in deeper pentest-style analysis against an authorized target, driven by real evidence from Keen Platypus security-recon Stages 1–4. Runs only through the kp-deep-test wrapper (real Strix CLI as engine). Never default, never cold-start, never generic scanning. Use when the operator explicitly opts into Stage 5 or asks for deep-test / adversarial analysis by name.
---

# Deep-test (adversarial analysis, opt-in)

You are doing an **opt-in** adversarial (deep-test) pass — deeper reasoning and agent-driven testing
**only** when the operator has explicitly authorized it, confirmed scope/budget/turn limits,
and you already have real evidence from security-recon Stages 1–4. This is **not** a default
continuation of recon, not a substitute for Stages 1–4, and **never** a cold-start generic
pentest.

Keen Platypus does **not** reimplement pentest tooling. The real **`strix`** CLI (installed
locally, e.g. via pipx) is the engine; **`kp-deep-test`** is the deterministic wrapper you
must use. It enforces the opt-in gate, invokes `strix` as a subprocess, reads the latest
`~/strix_runs/<run>/run.json` (and optional `findings.sarif`), normalizes evidence to
**SARIF 2.1.0** on stdout, and reports honest run status on stderr. **Do not** bypass the
wrapper with hand-built `strix` commands unless the operator explicitly names that exception
for debugging — the wrapper contract is the shipped process.

## Hard rules

- **Never activate by default.** No inheritance from another stage, no "full analysis" guess,
  no TUI navigation alone, no agent habit. Stage 5 / deep-test runs **only** after explicit
  operator opt-in **and** confirmed `--target`, `--scope`, `--budget-usd`, and `--max-turns`.
- **One authorized target per run.** Same discipline as security-recon: never pivot to a
  different host, never widen scope silently. `--scope full` is allowed **only** when the
  operator explicitly chose `full`; default suggestion is `diff` for versioned code when
  applicable.
- **Hypothesis-driven instructions only.** Any `--instruction` passed to `kp-deep-test` must
  cite concrete evidence from Stages 1–4 (exact nmap line, vuln-scan banner, CVE id + version
  range, correlation paragraph). **Never** send a generic "scan everything" or cold-start
  instruction with no prior KP evidence.
- **Never fabricate findings or SARIF fields.** Treat `kp-deep-test` stdout as normalized
  evidence. Missing `ruleId`, `level`, `message`, or `locations` in the engine output stays
  missing in KP SARIF — never invent values to "complete" the report (same discipline as
  `kp-cve-lookup` / Stage 3).
- **Honest termination status.** Read stderr for `run status=completed` vs any other status.
  **`completed`** is the only case where full coverage may be claimed. `stopped`, `failed`,
  partial, or missing `status` in `run.json` means **do not** report complete coverage — say
  what the real status was.
- **Never weaken a security gate** to make a run pass. False positives get tighter rules or
  operator-approved, auditable exceptions — never silent skips.
- **Never leak credentials** in logs, chat, SARIF, or notifications. Redaction discipline from
  earlier stages still applies; do not paste secrets from Strix output into tracked files.
- **Minimum scope per run.** Prefer the narrowest scope and budget/turn limits that answer the
  stated hypothesis. Escalation requires a **new** explicit operator confirmation — never
  auto-increase limits mid-run.
- **Target ownership / authorization** must be confirmed before any real call (same requirement
  as authorized lab recon — METATRON incident class). If authorization is unclear, stop and ask;
  do not run `kp-deep-test`.
- **Read-only on operator repo unless Strix is explicitly scoped to test** — KP's wrapper does
  not grant you permission to edit production code. Report fixes in words; remediation is human
  or a separate, explicit change request.

## Process

### 0. Preconditions — Stages 1–4 must exist

Do **not** run deep-test until security-recon Stages 1–4 have produced **real** output you
can cite:

| Stage | Wrapper | What you need as evidence |
| ----- | ------- | ------------------------- |
| 1 | `kp-recon` | Port/service inventory (verbatim nmap lines) |
| 2 | `kp-vuln-scan` | Web/header/nikto findings (verbatim) |
| 3 | `kp-cve-lookup` | NVD-backed CVE ids/ranges per evidenced version |
| 4 | Correlation (+ optional 4.5 Layer C/A) | Exploitability/mitigation read tied to those lines |

If any stage did not run or returned nothing, that absence is part of the evidence — do not
paper over it with a generic Strix instruction.

### 1. Confirm opt-in parameters (no silent defaults)

Collect and **confirm with the operator** before any subprocess:

| Flag | Rule |
| ---- | ---- |
| `--target` | Authorized **host/URL** (Strix **`-n`**, black-box) **or** an **existing local path** (Strix **`-t`**, white-box). A path-shaped value that does **not** exist (`./missing`, `/no/such`) is a **usage error** — never treated as a hostname. |
| `--scope` | `diff` unless operator explicitly requested `full` |
| `--budget-usd` | Explicit USD cap — **required**, no silent default |
| `--max-turns` | Explicit turn cap — **required**, no silent default |
| `--instruction` | Optional but, when present, must be hypothesis text derived from Stage 1–4 evidence |

The TUI Stage 5 screen and `kp-deep-test` CLI both enforce this gate; your job is to **not**
circumvent it in chat or scripts.

### 2. Run the deterministic wrapper (mandatory)

```text
kp-deep-test --target <host-or-url-or-existing-local-path> --scope diff|full --budget-usd <USD> --max-turns <N> \
  [--instruction "<hypothesis grounded in Stage 1–4 evidence>"]
```

- **Stdout:** SARIF **2.1.0** JSON (`version`, `$schema`, `runs[].tool.driver.name` =
  `kp-deep-test`, `runs[].results[]` copied without inventing fields).
- **Stderr:** Run directory resolution, `run status=…`, and notify warnings — read this
  **before** claiming success.
- **Exit code:** Propagates Strix/engine failure; non-zero exit means do not report a clean
  completed pass without acknowledging the failure.

Optional env (operator/debug only, not defaults): `KP_DEEP_TEST_STRIX_BIN` overrides the
`strix` binary path; `KP_NOTIFY_WEBHOOK_BIN` overrides end-of-run notify. Missing webhook
config is warn-only — never treat silence as proof of delivery.

**Do not** substitute direct `strix -n --target …` or `strix -t …` for step 2 in normal
process — `kp-deep-test` owns gate + SARIF normalization.

### 3. Interpret evidence (synthesize, don't fabricate)

1. Parse stderr for **`run status=completed`** vs any other status string.
2. Parse stdout SARIF: each `results[]` entry is one normalized finding; cite `ruleId`,
   `level`, and `message.text` when present — never add fields the JSON lacks.
3. Tie each finding back to the Stage 1–4 hypothesis you tested. If Strix returned nothing
   relevant, say so — empty or partial output is a valid outcome when status is honest.

### 4. Correction cycle (after findings)

When actionable issues are confirmed (not speculative):

1. **Triage by severity** using SARIF `level` and operator context — do not invent CVSS.
2. **Reproduce** with a PoC only when the operator explicitly wants reproduction and scope
   allows it — still within authorized target and limits.
3. **Fix** in the appropriate repo (human or explicit remediation PR) — not silently inside
   this skill's read-only reporting pass.
4. **Re-run** `kp-deep-test` with the same confirmed caps (or operator-approved new caps) after
   a fix is claimed. A finding marked **fixed** requires a **retest** with real wrapper
   output — never close without rechecking.

### 5. Notifications and PR comments — opt-in only

- End-of-run **`kp-notify-webhook`** may fire from the wrapper when configured — advisory,
  env-driven, never automatic proof of operator awareness.
- **Never** post PR/issue comments from this skill unless the operator explicitly asked and
  used the dedicated opt-in wrappers documented elsewhere (`kp-code-review-pr-comment` pattern
  applies to review missions; deep-test exports flow through SARIF + human triage unless a
  future operator-only wrapper is named).

## Reporting — synthesize, don't recite

Never dump full SARIF or full Strix logs into chat. State: target, scope, budget/turn caps,
**real** `run status`, count/severity of normalized results, and the hypothesis ↔ evidence
link. If status ≠ `completed`, lead with that — partial runs are normal and must not be
sold as full coverage.

After any edit to **this** skill, run `kp-harness-setup` before claiming the harness copy is
current: the zero harness loads skills from its user-global store, not from this clone
(issues #101/#102).

See also: `skills/security-recon/SKILL.md` Stage 5 (pipeline placement), `bin/kp-deep-test
--help` (CLI contract), `docs/LESSONS_LEARNED.md` §8 (engine vs KP gate), ADR-0004 (three
missions — deep-test is opt-in pentest reasoning, not a fourth mechanism).
