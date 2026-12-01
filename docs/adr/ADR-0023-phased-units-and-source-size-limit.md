# ADR 0023 — Phased review split into units by responsibility, and a source size limit

- **Status:** Accepted
- **Date (UTC):** 2026-11-24
- **Authors:** arquiteto-senior (Claude Code, keen-platypus)
- **Deciders:** operador

## Status history

- **2026-11-24:** Proposed — design of task 5.29
  ([#505](https://github.com/FabioLeitao/keen-platypus-share/issues/505), `docs/desenho/5.29.md`), based on PR #508
  (`e4754ce5`). Open questions Q1 and Q2 of the design wait for the project manager.
- **2026-11-24:** Accepted — aprovada pelo operador no chat em 2026-11-24. The limit is 1,200 lines; a future
  amendment is allowed.

## Context

`fpc/common/kpreviewphased.pas` reached 8,924 lines in 92 commits, one task at a time, and nobody (architect,
reviewer or project manager) asked for a split. Every design, review and fix of the phased review re-reads the
whole file, which costs time and model quota on every task. The churn is not spread evenly: five orchestrators
of 250 to 640 lines (`ExecutePhasedMatrixStages`, `RunBaseCore`, `RunPhasedCore`, `RunLadder`, `RunIssueCore`)
and the `interface` section take most of the commits. The leaves (parsers, deterministic checks, provider
profiles) barely change. About 28 module-level variables carry the state of a run across phases without
appearing in any signature. The tests reach 113 of the 119 interface routines.

## Decision

1. **Structure.** The phased review is 16 units named `kpphased<responsibility>`, one per responsibility:
   claims, args, profiles, diff, check, matrix, runstate, usage, call, ladder, outcome, history, report, run, pr
   and issue. The responsibility, public interface and order of each one are in the map of
   `docs/desenho/5.29.md`. Each unit uses only the units listed before it. The `kpphased` prefix is load-bearing:
   the path-based guards (no direct HTTP to a model, no hardcoded `zero exec`, no third-party mission labels)
   scan `fpc/common/kpphased*.pas`.
2. **Frozen interface.** `kpreviewphased` stays as the interface the two programs and the existing tests use:
   `RunPhased` plus type aliases and forwarding routines for the same names it exported at `e4754ce5`, and no
   new ones. A new routine goes to the unit of its phase and is tested there.
3. **Pure move first.** The split moves routine bodies byte for byte. Module state goes to the interface of the
   unit that writes it, without new accessors. Cleaning up inside each unit is a separate, later step:
   encapsulating that state, removing the setup duplicated across the four modes, and shrinking the
   orchestrators.
4. **Size limit: 1,200 lines per source file**, counted as `wc -l` counts lines. The limit covers files
   tracked by git with extension `.pas`, `.pp`, `.lpr`, `.go`, `.rs`, `.py` or `.sh`, plus `bin/*`, and test
   files count too. Files under `testdata/` and `vendor/` are excluded, and so are generated files that the
   gate names, each with a reason. 1,200 is the smallest round number that lets every unit of the map pass
   without an exception: the largest, `kpphasedrun`, has about 1,030 lines, because a pure move cannot split
   `ExecutePhasedMatrixStages`. The frozen interface has about 1,000. Healthy units of this repo already sit
   between 150 and 770 lines. The number flags a file that has stopped being read as one piece. It is not a
   target, and a file is never split only to get under it.
5. **Exception format.** A file above the limit is allowed only by a line in `scripts/unit-size-exceptions.tsv`:
   `path<TAB>ceiling<TAB>#issue<TAB>reason`. The ceiling is an integer above 1,200 and can only go down. A file
   that shrinks must lower its ceiling in the same commit, and an entry that is at or under the limit, or whose
   file is gone, must be removed. A new entry or a higher ceiling needs its own issue opened by the project
   manager, cited in the line, and shows up as a diff the reviewer checks. The gate cannot tell a raised ceiling
   from a new one, because it does not read history. The issue and the review carry that check.
6. **Gate.** `scripts/check-unit-size.sh` runs in `./scripts/check-all.sh` and in `--fast` (pre-push). It uses
   only `git`, `wc` and `awk`, prints nothing on success, and reports every failing file in one run. Its exact
   behaviour is in the design (contract 6) and is tested by `tests/bats/kp_unit_size.bats`. Mirroring it in
   `.github/workflows/security.yml` is left to a separate task, because it changes the CI cost of the org (ADR 0092).

## Alternatives rejected

- **Rewrite the phased review in Rust (or Go) instead of splitting it.** That changes behaviour, toolchain and
  tests at once, so nothing would prove that the review still does the same thing. The language question is
  the evaluation of #76 and gets its own ADR. A split along responsibilities also makes a later port cheaper,
  because one unit can move at a time.
- **Bazel or another build system to enforce module boundaries.** The repo builds FPC with one `fpc` command
  per program and a unit search path. The cross-compile matrix of #138 and the CI minutes budget (ADR 0092,
  keen-platypus#172 to #181) already dominate the cost. A new build system adds a toolchain, a cache and a
  learning curve for every harness, and buys a check the compiler already gives: an FPC unit cannot use what
  is not in another unit's interface. A small shell gate covers the one thing the compiler does not, file size.
- **Split by line count (cut the file into N equal parts).** Rejected by the rule "deep is not big". The parts
  would share every global and every type, and each task would still read all of them.
- **Delete the facade now and point the tests at the new units.** That changes tests, so the tests could no
  longer prove that the split changed nothing. It is deferred to Q1, after the cleanup.
- **An exception marker inside each file.** Rejected: a central list shows every exception, its ceiling and its
  issue in one diff, and a marker inside a large file is easy to miss in review.

## Consequences

- A phased task reads one unit of 200 to 1,000 lines instead of 8,924, and its review diff names the phase it
  touches.
- The facade is shallow on purpose (113 of its 119 routines exist for the tests). That is the cost of proving
  the split with untouched tests.
- The module state stays visible in the interfaces of the units that own it until the cleanup encapsulates it.
  The split makes this existing leak visible but does not fix it.
- Ten legacy files start with an exception, among them `kpreviewtier0.pas`, `kpcodereview.pas`, `kphealth.pas`,
  `tui/main.go` and `testkpreviewphased.pas`. Each can only shrink. Adding tests for the phased review now
  means a new test unit, not a longer `testkpreviewphased.pas`.
- `kpcommon.pas` (1,191 lines) has almost no room left. New shared helpers go to a unit of their own.
- The same criterion (1,200 lines, central exception list with a ceiling that only goes down) is meant to be
  reused in other repositories, for example projectAgents.
