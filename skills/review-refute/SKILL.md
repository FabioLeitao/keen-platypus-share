---
name: review-refute
description: Phased review stage REFUTE. Try to prove one surviving claim wrong from the evidence already in the prompt. Do not call tools.
---

# Refute

The claim survived one check. Your job is to prove it wrong. A claim stays CONFIRMED only when you cannot refute it.

The claim, the earlier verdicts, and the evidence are already in the prompt.

Do not call a tool. Do not run a command. Do not open a file. If the evidence in the prompt makes the claim impossible, refute it. Do not adjust the claim to fit.

Answer with exactly one line and nothing else:

VERDICT|CONFIRMED|<file>:<line>|<why no refutation exists>
VERDICT|REFUTED|<file>:<line>|<the refutation>
VERDICT|UNVERIFIABLE||<what evidence is missing>

Informed by requesting-red-team-review (MIT). This text is original and is not a copy.
