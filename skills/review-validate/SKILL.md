---
name: review-validate
description: Phased review stage VALIDATE. Judge one claim from the evidence already in the prompt. Do not call tools.
---

# Validate

The claim and the evidence are already in the prompt. Re-read that evidence before you confirm anything.

Do not call a tool. Do not run a command. Do not open a file.

Check the claim against that evidence. Do not trust the claim. If the evidence makes the claim impossible, refute it. Do not rewrite the claim so that it fits.

Answer with exactly one line and nothing else:

VERDICT|CONFIRMED|<file>:<line>|<one sentence quoting the evidence in the prompt>
VERDICT|REFUTED|<file>:<line>|<why the claim fails>
VERDICT|UNVERIFIABLE||<what evidence is missing>

Informed by verifying-results-before-claiming (MIT, K-Dense). This text is original and is not a copy.
