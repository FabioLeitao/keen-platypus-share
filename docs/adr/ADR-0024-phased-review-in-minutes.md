# ADR 0024 — Phased review in minutes: deterministic first, set scanners once, bounded parallelism, hunks and batches

- **Status:** Proposed
- **Date (UTC):** 2026-12-02
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-25:** Proposed in the design of task 5.36 (comment on
  #515 (dev repo issues #515)), items 1 to 5. Slices 1 and 2 (item 1, stage 1 in
  parallel, LLM budget from the end of stage 1) shipped in PR #517 (`e30cac3a`).
- **2026-12-02:** Items 6 to 9 added (`docs/desenho/5.36.md`, Part II), after the measurement of 2026-12-01.

## Context

A PR review took more than 60 minutes (PR #508). After #517, a cyber review via the cano (`--pr`, deadline 300 s)
still ends `inconclusive · budget_exhausted`.

Measured on 2026-12-01, `docs/desenho/5.36.md`, Part II:
- **Stage 1 in `--base`:** 226 s of the 240 s budget, because it runs serially and its budget counts from the
  start of the run.
- **Stage 1 in `--pr`:** about 55 s, in parallel and outside the LLM budget. The budget runs out inside the
  serial LLM questions, at 61 to 97 s per call on the free tier.
- **Cost per file:** about 8 s, almost all of it fixed per-process cost repeated for every file:
  - semgrep: about 4.8 s per process, which is loading `p/default`, not downloading it;
  - trusted gitleaks: one bare clone of the whole repository and a full-history `gitleaks git .` for every
    file, with an identical result each time.
- **One semgrep process over 26 files:** 3.6 s, with the same finding as the 26 single-file runs.

## Decision

1. Stage 1 is a result of its own: printed to stdout and written to a provisional report before stage 2.
2. `--pr` has a default deadline of 300 s (amends ADR-0021 item 2). It is not wired in production yet. The cano
   passes the deadline explicitly.
3. LLM calls run through one coordinator and N channels (processes), with no threads, and results are applied in
   a deterministic order.
4. The matrix rows gain `tools`, `batch` and `on_unverifiable`. `pr.json` sends only hunks, and the whole file
   only on demand.
5. The defaults S14 to S19 wait for the operator.
6. **Set scanners once.** In stage 1, semgrep (one process per rule-pack group: rust, python, default, always with
   `p/secrets`) and gitleaks run once over the whole file set, through `kp-code-review --set <NUL-separated list>`.
   - The per-file linters stay in the stage-1 pool. Their children run with
     `KP_CODE_REVIEW_SET_SCANNERS=deferred`.
   - The scanner logic stays in `kp-code-review` (new unit `kpcodereviewset`), not duplicated in the phased
     review.
   - A failure of the set job is a `stage1_failed` refusal, like the failure of a file.
7. **Equivalence with the serial run is defined on `signals[]`** (as a set, ordered by file and line), not on the
   stage-1 text. A gitleaks finding appears once, not once per file.
8. **Every entry point that runs stage 1 (`--pr` and `--base`) uses the same routine.** In both, the LLM budget
   starts at the end of stage 1, and a run with stage 1 complete and the LLM partial ends `partial` with exit 0.
9. **The report separates the two clocks.** `budget` gains `stage1_s` and `llm_elapsed_s` (additive, optional).
   The `- orçamento: ` stdout line shows both, and `elapsed_s` keeps its meaning.

## Consequences

- **Stage 1 time:** it drops from about 8 s per file to roughly one semgrep run plus one gitleaks run (8 to 15 s
  for about 30 files, projected). The peak in `/tmp` (tmpfs) drops from P1 bare clones to one.
- **The set job is a single point of failure for stage 1.** Its timeouts must be calibrated on the largest
  repository (data-boar) before the slice ships.
- **The per-file `{scanner}` text of semgrep is rendered from JSON.** The prompt format changes, and `signals[]`
  do not.
- **`--base` changes exit status on an LLM cut:** `failed`/1 becomes `partial`/0. The cano calibration must know
  (FabioLeitao/projectAgents#117).
- **This does not make the cyber review conclusive by itself.** With the current tier, only items 3 and 4 (slice
  4) fit about 27 questions in 240 s.
