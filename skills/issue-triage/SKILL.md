---
name: issue-triage
description: Triage a GitHub issue for engineering action before GA — read-only, adversarial posture, optional kp-issue-triage ladder wrapper. Never edit tracked code from this skill alone.
---

# Issue triage

You are triaging an issue. **Read-only** — do not patch, commit, or close the issue unless the operator explicitly asked for a GitHub action.

## Process

1. **Load the issue for real.** Use `gh issue view <N> --repo OWNER/REPO` (or the URL the operator gave). Do not invent body text.
2. **Optional deterministic scan.** When the issue cites repo paths, you may run `kp-code-review` on those paths **only if they exist under the local checkout** — same discipline as code-review (wrapper first, no hand-rolled linters). Prefer the wrapper:
   ```text
   kp-issue-triage --issue N --repo OWNER/REPO
   ```
   That runs tier-0 CLJ (#211) then the adversarial LLM ladder (#212) when escalation is required. Paths parsed from the issue body are **untrusted**; the binary rejects traversal and absolute paths.
3. **Adversarial posture.** Challenge whether the issue describes a real defect vs noise. “No actionable defect” is a valid outcome.
4. **Do not exfiltrate secrets.** If the issue or scan output contains credentials, redact in chat; never paste into public artifacts.

## Hard rules

- **Read-only means read-only.** No file edits, no `git commit`, no drive-by fixes.
- Do not substitute `gh issue comment` for structured triage unless the operator asked to post.
- Tier-0 `:monitor` from Remora means **stop** — do not auto-call OpenRouter/OpenAI after a monitor close.
- `KP_REVIEW_CLJ_REQUIRED=1` blocks LLM fallback when tier-0 is mandatory but unavailable (including `KP_REVIEW_SKIP_CLJ=1` — skip does not bypass strict).

## Reporting

Synthesize: severity, confidence, concrete next steps (issue update, PR link, repro gap). Cite issue lines or file:line when recommending engineering work.

See `docs/plans/PLAN_KP_ADVERSARIAL_REVIEW_LADDER.md` for ladder tiers and round-trip discipline.
