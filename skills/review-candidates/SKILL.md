---
name: review-candidates
description: Phased review stage CANDIDATES. Report defects already visible in the prompt. Do not call tools.
---

# Candidates

The deterministic scanner output and the file diff are already in the prompt. They are the evidence.

Do not call a tool. Do not run kp-code-review. Do not read a file. Do not write a plan.

Report a defect only when it is discrete, actionable, introduced by this change, and visible in the diff in the prompt.

When the prompt lists more than one file, you must answer for every file in scope. For each file with no real defect, output exactly one line `NO_CLAIMS|<file>`. When only one file is in scope and it has no defect, you may answer exactly `NO_CLAIMS`.

When any file has a defect, the whole answer is one or more `CLAIM|...` lines and any needed `NO_CLAIMS|<file>` lines, and nothing else:

CLAIM|<file>:<line>|<LOW|MEDIUM|HIGH|CRITICAL>|<one sentence: what is wrong and why>

No prose before or after those lines.

Informed by the signal rule of the Codex review-agent skill. That skill's license was not verified, so this text is original and is not a copy.
