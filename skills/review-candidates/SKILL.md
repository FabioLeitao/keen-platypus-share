---
name: review-candidates
description: Phased review stage CANDIDATES. Report defects already visible in the prompt. Do not call tools.
---

# Candidates

The deterministic scanner output and the file diff are already in the prompt. They are the evidence.

Do not call a tool. Do not run kp-code-review. Do not read a file. Do not write a plan.

Report a defect only when it is discrete, actionable, introduced by this change, and visible in the diff in the prompt. If none is, the whole answer is:

NO_CLAIMS

Otherwise the whole answer is one or more lines, and nothing else:

CLAIM|<file>:<line>|<LOW|MEDIUM|HIGH|CRITICAL>|<one sentence: what is wrong and why>

No prose before or after those lines.

Informed by the signal rule of the Codex review-agent skill. That skill's license was not verified, so this text is original and is not a copy.
