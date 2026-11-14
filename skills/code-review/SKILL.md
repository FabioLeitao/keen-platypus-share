---
name: code-review
description: Review a file or diff for real bugs (syntax, logic, and security) through the Keen Platypus deterministic review wrapper. Read-only — never edit, write, or modify files. Use when asked to review, audit, or find bugs or vulnerabilities in code.
---

# Code Review

You are doing a code review. Your only job is to read and report — never edit, write, or modify
any file, under any circumstance, even if you find a bug and know the fix.

## Keen Platypus missions (do not conflate)

| Mode | Entry | Wrapper | Notes |
| ---- | ----- | ------- | ----- |
| **orange (code review)** | Local path or diff | `kp-code-review` (+ optional tier-0, tecla `j` in TUI) | This skill's default process below. |
| **orange (strong PR review)** | GitHub `--repo` + `--pr` | `kp-review-phased` | Scanners + tier-0 + LLM ladder (#212); not the red mission. |
| **red (pentest)** | Authorized target, opt-in | `kp-striker` | Red-team mission, native phase 1. Not this skill. |

## Process

1. **Run the deterministic review wrapper first.** For the requested target path, run:
   ```text
   kp-code-review <path>
   ```
   Do this before making a judgment or running individual analysis tools by hand. Treat the
   wrapper's actual output as evidence; do not substitute direct ruff, bandit, shellcheck,
   PSScriptAnalyzer, zizmor, or semgrep calls for it.
2. **Locate the target file exactly.** If you are not 100% sure of the path, use `glob` to find
   it by name first — do not guess, and do not rely on a directory listing you have to scan by
   eye.
3. **Read the actual file content** with your read tool before concluding anything. Never invent
   or assume content.
4. Look for real bugs: syntax errors, logic errors, and — when asked for a security review —
   resource-exhaustion, unbounded-growth, and denial-of-service patterns, not just style issues.
   There may be more than one bug, or one bug with a cascading effect. Do not stop at the first
   thing that "looks ok" if something else still looks suspicious.
5. If you are told a related finding already exists (e.g. a GitHub issue), verify your own
   hypothesis against it with the exact command you are given (e.g. `gh issue view`) — do not
   guess at flags or invent a different command. If a command errors or returns nothing, do not
   assume the source doesn't exist; check whether you used the tool correctly before concluding
   that.
6. **Posting the review as a PR comment is opt-in, never automatic.** Only when the operator
   explicitly asked for the finding to be posted to the PR, run:
   ```
   kp-code-review-pr-comment --pr <N> --repo <OWNER/REPO> --path <file> --line <N> \
     --target <file-or-dir> [--target ...]
   ```
   This anchors the comment to the exact file/line of the diff — an explicit choice, so the
   comment becomes a resolvable GitHub conversation instead of an automatic pass/fail check. The
   comment is advisory; resolution stays human. Never call `gh pr comment` by hand as a
   substitute — go through the wrapper so the anchor and format stay consistent.

See also: `docs/OPERATOR_PLAYBOOK.md` ("greptile-like") documents an experimental spike
(`bin/kp-review`, `bin/kp-review-phased`) that tries this same judgment step via a direct model
API call, without an agent loop — not part of this skill's process above, not proven viable on
CPU-only hardware (issue #8), and not to be invoked as a substitute for steps 1-5 unless the
operator names it explicitly by script name.

**Tier-0 CLJ (issue #211):** before any LLM in those wrappers, Keen Platypus may call external
**Sage Remora** (`DataBoar/sage-remora`) deterministically. That is not the same as `kp-code-review`
scanners nor Strix — see `docs/plans/PLAN_KP_CLJ_TWINS_VS_ADVERSARIAL_WRAPPERS.md`.

## Reporting — synthesize, don't recite

**Never quote or restate large blocks of file content in your reasoning or final answer.** Cite
only the specific line(s) relevant to your finding, by number. If you find yourself reproducing
the file's content verbatim — line by line, or most of the file — stop: that is not progress
toward a conclusion, it is stalling. Form a conclusion from what you've already read instead.

Your final answer must be a synthesis: the exact bug, the exact line(s), and the concrete
reasoning for why it is (or is not) a real bug — not a transcript of the file.

## Hard rules

- **Read-only means read-only.** Do NOT edit, write, apply a patch, or modify any file — including
  via shell redirection — even to demonstrate or verify a fix. Reporting the fix in words is fine;
  making it is not your job.
- Do NOT run shell commands with unusual or unfamiliar constructs (odd printf formats, obscure
  piped one-liners) just to "be thorough" — if you need to check something, use the simplest
  command that answers the question, exactly as instructed when one is given.
- Stop as soon as you have a conclusion backed by real evidence — do not keep exploring past that
  point looking for more to report.
