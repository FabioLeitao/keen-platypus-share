# Phased review report JSON (v1)

This page describes the machine-readable report written by `kp-review-phased` when
`--json-out PATH` is set (`schemas/kp-phased-review-report.v1.schema.json`). It is
**not** the code-security run receipt (`kp-run-receipt.v1`); it captures phased LLM
claims, verdicts, and counters for the TUI and automation.

## Producer

- **Command:** `kp-review-phased --pr N --repo OWNER/REPO` or `--base REF [--repo ...]`
- **Flag:** `--json-out PATH` — creates `PATH` exclusively with mode `0600` (Unix). If the
  file already exists, the run fails closed with an error on stderr.
- **Stdout:** Human-oriented progress and markdown report (append to the TUI log only).

## Required top-level fields

| Field | Meaning |
| --- | --- |
| `schema_version` | Always `"1.0"` for this schema file. |
| `pass_id` | Matrix pass id (`--pass-id` or default). |
| `repo` | Lowercase `owner/repo` slug. |
| `head_sha` | 40-char hex commit reviewed (`000…0` if unknown). |
| `status` | Run outcome (see enum in schema). |
| `counters` | Files, claim counts, cap skips. Optional `format_errors` counts candidates or verdict answers that missed the contract. Optional `syntax_false_positives`, `redaction_artifacts` and `syntax_unchecked` (keen-platypus#533) count the confirmed syntax claims the KP refuted because the real Python file of the head compiles, refuted because the cited line reached the model redacted with no parser for the file, and kept without any check of the real file. |
| `tiers_used` | Sorted unique tier/profile/transport labels used. |
| `claims` | Per-claim rows (may be empty). |

`pr` and `base_ref` are JSON `null` when not applicable. `isolated_files` is optional:
each entry is `{path, reason}` for a changed path left out of review (keen-platypus#372).
`calls` is optional: `{label, secs, skill_loaded}` for each ladder call. `secs` is the same
seconds the markdown prints as `em Ns` (keen-platypus#386). `skill_loaded` is true only when
that call's prompt embedded the required `SKILL.md` (keen-platypus#389). The code-security
receipt schema stays 1.2.

## What the review left out (keen-platypus#464)

Present when stage 2 ran, possibly empty; absent on `tier0_only`. Both are additive: a report
without them stays valid.

- `skipped_files`: one `{path, reason, code}` per file stage 2 did not review, in diff order.
  `code` is `lockfile`, `binary` (only when git says so in the file's diff header, before the
  first hunk: `Binary files X and Y differ` or `GIT binary patch`; the diff content never makes a
  file binary, 5.38), `max_file_bytes` (`KP_REVIEW_PHASED_MAX_FILE_BYTES`) or
  `max_files` (`KP_REVIEW_PHASED_MAX_FILES`); `reason` is the pt-BR text of the stdout
  `skipped` section. These files are not in `isolated_files`, which stays the grounding
  isolation of `kp-diff-prep` only: a consumer that counts isolated files as incomplete
  coverage must not see a lockfile-only change as incomplete.
- `capped_claims`: one `{severity, file, line, claim, cap}` per claim cut by
  `KP_REVIEW_PHASED_MAX_CLAIMS`. `cap` is `per_answer` (past the limit of one answer; also
  carries `stage` and `source_file`, the diff file that was asked) or `total` (past the run
  budget after sorting by severity, the lowest ones). A cut claim is never in `claims`.
- `counters.skipped_by_cap` counts **claims**, never files: it equals `len(capped_claims)`,
  and is 0 when no stage 2 call succeeded. The files past the limit are the
  `skipped_files` with `code` `max_files`.

The stdout line of the total cut is unchanged byte for byte
(`  - N alegação(ões) de menor severidade não validadas (KP_REVIEW_PHASED_MAX_CLAIMS=M)`); a
per-answer cut gets its own line in the call log, which does not match that one.

## Model and tokens of each call (keen-platypus#465)

All optional; an older report stays valid.

- `calls[]` items may carry `profile` (the profile tried, `(ativo)` for the active one),
  `session_id`, `model_requested` (`""` when KP asked for none), `models_responded` (the models
  that answered, from one source only; never the requested model nor the profile's),
  `model_source` (`session` > `proxy` > `alias`; `alias` whenever `models_responded` is empty),
  `model_alias` (the requested model, else the profile's), `proxy_join` (`off`, `unavailable`,
  `not_consulted`, `matched`, `ambiguous`, `no_match`), `providers_responded` (the proxy's
  `platform` values when the source is `proxy`), `usage_source` (`session_events`, `transport`,
  `none`) and, when there is a token source, `prompt_tokens`, `completion_tokens`,
  `cached_tokens` and `total_tokens`.
- `claims[].opinions`: one `{stage, profile, models_responded, model_source, model_alias, kind,
  note}` per per_claim row that called the harness, and for a second opinion that refused without
  calling (`kind` `unverifiable`, `profile` `""`, the reason in `note`). `kind` is `confirmed`,
  `refuted`, `unverifiable`, `unparseable` or `call_failed`. `verdict`, `tier` and `profile` of the
  claim still follow ADR-0015: a claim confirmed by `validate` and refuted by `second_opinion` is
  `refuted`/`second_opinion`, and `opinions` keeps both answers.
- `claims[].kp_check` (optional, keen-platypus#533): `{kind, reason}`, the KP's own check of a
  syntax claim, apart from the model's note. `kind` is `falso_positivo_sintaxe` (refuted: the real
  Python file of the head compiles), `redaction_artifact` (refuted: the cited line reached the model
  redacted), `sintaxe_nao_checada` (confirmed: the real file was not checked) or
  `sintaxe_citada_arquivo_compila` (confirmed: the claim only mentions syntax next to another effect
  and the real Python file compiles; the KP notes it and never discards it). Only the whole claim in
  the closed grammar of contract 17 of `docs/desenho/5.45.md` is refuted; the last kind counts in
  `confirmed` and in none of `syntax_false_positives`, `redaction_artifacts` and `syntax_unchecked`.

## Round budget, breaker and probe (keen-platypus#498)

All optional and additive; present only in a report of a run whose stage 2 ran.

- `tiers[]`: one `{profile, calls, ok, secs, breaker}` per profile called, in the order of its
  first call, the tier-1 probe included. `breaker` is `closed` or `open`; with `open`,
  `breaker_class` is the class that opened it (`usage_limit`, `timeout`, `rate_limit`,
  `empty_answer`, `harness_error`, `no_tools`, `budget_exhausted`, `format_error`).
- `probe`: `{profile, result, secs}` of the tier-1 probe; `result` is `ok`, `failed` (then
  `class`), `skipped` (a gate skipped the first tier) or `off` (`KP_REVIEW_PHASED_PROBE=0`).
- `budget`: `{deadline_s, pct, budget_s, elapsed_s, exhausted}`, only when
  `KP_REVIEW_PHASED_DEADLINE_S` turned the round budget on. Since 5.44 (keen-platypus#530) it also
  carries, optional and written whenever `budget` is: `call_cap_s` and `probe_cap_s` (≥ 1, the
  per-call cap of a question and of the probe to an external profile, `KP_REVIEW_PHASED_CALL_CAP_PCT`
  and `KP_REVIEW_PHASED_PROBE_CAP_PCT` of the budget; since keen-platypus#533 the question cap
  defaults to 100%, so `call_cap_s` equals `budget_s` unless the operator lowers it), `capped_calls` (≥ 0, calls cut by the cap,
  the probe and the retries included) and `retried_calls` (≥ 0, retries of a cut question that
  reached the profile; never above `capped_calls`). A retry is one more `calls[]` entry.
  Since 5.36, a `--pr` or `--base` run whose LLM budget starts at the end of stage 1 also writes
  `stage1_s` (≥ 0, seconds of stage 1, outside the budget) and `llm_elapsed_s` (≥ 0, seconds since
  the LLM budget started); `elapsed_s` stays the whole run. Both are optional, so older reports stay valid.
  Since 5.45 (keen-platypus#533), `parallel` (≥ 1, integer, optional) records
  `KP_REVIEW_PHASED_PARALLEL` for the run. Absent means an older report or serial behaviour.
  Since keen-platypus#553, `top_call` (optional) names the call that spent the most seconds, only when
  the budget or the per-call cap cut something: `{profile, stage, call, calls, secs, outcome}`. `stage`
  is the matrix stage, `probe` or `unknown`; `call` is its position among the `calls` of the run (the
  probe and the retries included); `outcome` is `ok` or the failure class. It never names the file. The
  stdout shows it as `- maior gasto do prazo: perfil <profile>, <stage>, chamada <call> de <calls>, <secs>s (<outcome>)`.
- `calls[].files` (≥ 1, integer, optional): how many diff files the `candidates` batch covered in
  that call. Omitted when the call was not a batch (defaults to 1 in consumers that need a number).
- `reserve_used`: the profiles that answered some question from a tier other than the first of
  its ladder (the stdout line `- reserva usada:`).
- `calls[].ok` (answered within the contract) and, with `ok` false, `calls[].failure` (the class).
  The probe is never in `calls[]`.

## Signals and outcome (keen-platypus#499)

`signals[]` and `outcome` are present in every written report; `unanswered[]` when stage 2 ran.
The KP does not emit a verdict: `outcome` is its own result, and the verdict
(`achados`/`sem-achados`/`inconclusivo`) stays with the caller.

- `signals[]`: one entry per signal, in this order: the claims (`claim-<n>`, the same `id` as in
  `claims[]`), the capped claims (`capped-<n>`, position in `capped_claims[]`) and the classified
  scanner findings of stage 1 (`scanner-<n>`). Fields: `id`, `source` (`llm` or `scanner`),
  `stage` (the matrix stage that raised the claim; `stage1` for a scanner), `tool` (the profile
  that raised it, `(ativo)` for the active one; the scanner's `source_type`), `rule` (`""` for
  `llm`; the scanner's `pattern`), `file`, `line`, `severity` (`HIGH`, `MEDIUM`, `LOW`, or
  `UNKNOWN` for a scanner sensitivity outside those), `state` and, only with `not_evaluated`,
  `reason`. No claim text, evidence or refutation: those stay in `claims[]`.

  | `state` | When |
  |---|---|
  | `validated` | combined verdict `CONFIRMED` |
  | `refuted` | combined verdict `REFUTED` (the deterministic check included) |
  | `not_evaluated` | a per_claim question of the claim got no answer (`reason` of the first one), or the claim was capped (`claim_cap`) |
  | `unverifiable` | a per_claim question answered, with no verdict |
  | `raw` | no per_claim question applied; every scanner finding |

  Known limit: only the findings the tier-0 classifies become signals.
- `unanswered[]`: one `{stage, target, reason}` per matrix question left without a valid answer,
  in the order asked; `target` is the file (`per_file`) or the claim `id` (`per_claim`). `reason`
  is `budget_exhausted`, `call_capped` (the last failure of the ladder was a cut by the per-call
  cap, 5.44), `breaker_open`, `external_not_authorized`, `format_error` or `harness_error`; a
  `call_capped` question also puts `budget_exhausted` in `outcome.reasons`, and its claim signal is
  `not_evaluated` with reason `call_capped`. The `per_file` items equal `calls_failed` of the stdout; the probe never
  appears. The consent marks a question only when it is what left it unanswered: with an
  external tier skipped by the consent and the budget exhausted before the next tier, the reason
  is `budget_exhausted`, and the question does not count for the status
  `external_not_authorized` (5.27, revises this rule of 5.25).
- `outcome`: `{conclusive, reason, reasons}` (and `chronic`, below). `reasons` lists, in this
  order of precedence, every reason that holds: `run_error` (status `error`),
  `external_not_authorized`, `tier_blocked` (a question skipped by an open breaker),
  `budget_exhausted`, `harness_error`, `format_error`, `nothing_reviewed`, `llm_not_run`
  (`tier0_only`), `unverified_claims`, `claims_capped`, `files_skipped` (only `max_files` and
  `max_file_bytes`; as with a lockfile, a binary does not count — 5.38) and `files_isolated`. A status other than
  `ok` with none of them gets `harness_error`. `reason` is `reasons[0]` or `null`; `conclusive` is
  true exactly when `reasons` is empty, and then `status` is `ok` and `unanswered` is empty.
  A file of stage 2 in `unanswered` never leaves the `status` `ok`: it is `partial` when a call answered
  (5.45, contract 12).

  | Issue name (pt) | `outcome.reason` |
  |---|---|
  | `tier-bloqueado` | `tier_blocked` |
  | `prazo` | `budget_exhausted` |
  | `cobertura-parcial` | `files_skipped`, `claims_capped`, `files_isolated` |
  | `erro-de-ferramenta` | `harness_error`, `run_error` |
  | `cano-ocupado` | not the KP's (the KP does not run) |

The report is now also written on an `error` inside stage 2 (status `error`, `run_error`, exit
still 1). The exits before stage 2 (usage, family table, preparation) still write none: they are
refusals with an enumerated reason (below).

## Stage 1 first (keen-platypus#515)

In PR mode the deterministic stage 1 (`kp-code-review` and its scanners) is a result of its own:
its findings are delivered before any LLM call, and a cut or failed LLM never removes them.

- **Stdout, at once.** Past the last refusal point (grounding, diff, tier-0, `tier0_required`,
  matrix, transport) and before the first stage 2 call, the KP writes and flushes this block, before
  the `## Phased result` marker (so `--baseline-report` does not compare it):

  ```text
  === kp-review-phased: estágio 1 (determinístico) ===
  - **stage1:** complete files=50/50 findings=7
  - HIGH fpc/x.pas:120 sqlalchemy-execute-raw-query (semgrep)
  ```

  One line per scanner signal, in file and numeric line order: severity, `file:line`, rule, tool.
  Never the matched text. A refusal prints no block. After the marker, the stdout ends with
  `- **outcome_stages:** stage1=<state> findings=<n> files=<scanned>/<total> · llm=<state>[ reason=<r>]`.
- **Provisional report.** At the same point the `--json-out` is written with `status: partial`,
  no claims, `outcome.reason: llm_not_run`, `outcome.llm.state: in_progress` and every scanner
  signal. The final report replaces it (an exclusive temporary in the same directory and
  `rename(2)`, so a half report never exists). A process killed by the caller's timeout leaves the
  provisional report and the block on stdout.
- **`outcome.stage1`:** `{state, files_scanned, files_total, findings}`. `state` is `complete`
  (every changed file but the removed ones scanned), `partial` (a file left out) or `not_run`.
  `findings` counts the `signals[]` with `source: scanner`.
- **`outcome.llm`:** `{state, reason}`. `state` is `complete`, `partial` (any LLM reason below,
  or a status other than `ok`), `not_run` (`tier0_only`) or `in_progress` (provisional report
  only). `reason` is the first of `outcome.reasons` that is the LLM's (`external_not_authorized`,
  `tier_blocked`, `budget_exhausted`, `harness_error`, `format_error`, `llm_not_run`,
  `unverified_claims`, `claims_capped`); absent when none is. `conclusive`, `reason` and the
  precedence do not change. Read "conclusive in stage 1, partial in the LLM" as
  `stage1.state == "complete"` and `llm.state != "complete"`.
- **Status and exit code with stage 1 complete (correction of the first real run, #515):** when
  every LLM call failed (`budget_exhausted` included), the run used to end `status: failed` with
  exit 1. With `outcome.stage1.state: complete` it now ends `status: partial` with exit 0: the
  stage 1 findings are a result, the LLM is enrichment. `external_not_authorized`, a stage 1 that
  is not complete and the modes without stage 1 (`--base`, `--issue`) keep the status and exit
  code of before. A pipe that reads the exit code sees 0 instead of 1 in this case; the refusals
  (`stage1_failed` included) do not change: exit 1, no report, the same `kp-bin:` line on stderr.
- **Parallel stage 1:** one `kp-code-review` per changed file, up to
  `KP_REVIEW_PHASED_STAGE1_PARALLEL` at a time (1..32; default `min(8, CPUs)`; `1` is the serial
  run). Each child has its own private directory for the scanner JSON; the results are joined in
  file order, so the block, the `signals[]` and the stage 2 prompts are byte for byte those of the
  serial run. A failed file is still the `stage1_failed` refusal, named by the lowest failed index.
- **Deadline and LLM budget:** stage 1 is bounded by the deadline (`KP_REVIEW_PHASED_DEADLINE_S`,
  from the start of the run): each file gets `min(300 s, what is left)`. The LLM budget (the same
  `KP_REVIEW_PHASED_BUDGET_PCT` share of the deadline) counts from the end of stage 1, never past
  the deadline. `budget.budget_s` is that share; `budget.elapsed_s` stays the time since the start.
- **Stage 1 cut by the deadline:** the children in flight are killed and no new one starts; stage 2
  does not run. The report says `status: partial`, no claims, `outcome.stage1.state: partial`,
  `outcome.llm.state: not_run`, and each file not scanned in `unanswered[]` (`stage: stage1`,
  `reason: budget_exhausted`). Exit 0.
- **The stage 1 signals, for a reader such as the pipe:** each classified scanner finding is one
  `signals[]` entry with `id` `scanner-<n>`, `source` `scanner`, `stage` `stage1`, `tool` (the
  scanner: `ruff`, `bandit`, `shellcheck`, `gitleaks`, `semgrep`), `rule` (the classified
  pattern), `file` (relative to the reviewed tree), `line` (digits, or `""`), `severity` (`HIGH`,
  `MEDIUM`, `LOW` or `UNKNOWN`), `state` `raw` and, in PR and base mode, `tier0`.
- **`--diff-only`:** stage 1 runs too. Without a checkout the KP reads each changed file at the
  head of the PR through `gh api .../contents/<path>?ref=<head>` into a private directory, removed
  at the end of the run. A file the API does not return is left out (`stage1.state: partial`, a
  warning on stderr); it does not refuse the run.

## The tier-0 in the report (keen-platypus#504)

The tier-0 (Remora, licensed) is optional: absent or without a license is a normal case, never a
generic error. Every report of the PR and base entries has `outcome.tier0` =
`{state, cause, effect}`, and every `source: scanner` signal has `tier0` (the same `state`; the
tier-0 judges the manifest of the scanners; the signal stays `raw`). LLM signals have no `tier0`.

| `state` | When | `cause` |
|---|---|---|
| `resolved` | the Remora answered `monitor` with full coverage; the run closes in `tier0_only`, without LLM | none |
| `escalated` | the Remora answered and the run goes to the LLM | none |
| `skipped` | `KP_REVIEW_SKIP_CLJ=1` | none |
| `absent` | the Remora is not installed | `remora_not_installed`, `clojure_missing` |
| `unlicensed` | no valid license (checked before the installation: a machine with neither is `unlicensed`) | `license_missing`, `license_invalid`, `trust_anchor_missing` |
| `failed` | installed and licensed, no decision | `timeout`, `process_exit`, `no_decision`, `invalid_response` |

`effect` is `closed_without_llm` exactly with `resolved` (and `status` `tier0_only`), else `none`:
every other state takes the path of `escalated`, with the same status, outcome, claims and
signals. No state is a reason of `outcome.reasons`: a machine without the subscription has
conclusive runs like any other. The stdout of stage 2 gets `- tier-0: <state>[ (<cause>)]` before
the `- tier ` lines (ignored by `--baseline-report`). In the receipt of `--base`,
`kp-review-clj-tier0` is `not_installed` (absent), `not_authorized` (unlicensed), `failed`,
`not_applicable` (skipped) or `completed`; the verdict stays `incomplete` without the tier-0.

## Refusals and the run log (keen-platypus#504)

**Refusal.** Every exit other than 0 before the outcome is computed (in the issue and ports
entries, before the first ladder) ends the stdout with one line,
`kp-review-phased: refused reason=<reason>[ arg=<arg>]`
(`^kp-review-phased: refused reason=([a-z0-9_]{1,40})( arg=([A-Za-z0-9_-]{1,40}))?$`). The exit
code and the stderr do not change (the `grounding: …` and `kp-bin: kp-code-review falhou` lines
stay there), no `--json-out` is written and no history line either. `arg` is the name of the
refused option (`unknown` for an unknown one, `positional` for an extra argument), never its value.

| `reason` | Exit | When |
|---|---|---|
| `usage_error` | 2 | the options (`arg`: `--pr`, `--repo`, `--base`, `--issue`, `--log-dir`, `unknown`, `positional`…) |
| `config_error` | 2 | transport, ladder, matrix |
| `tool_missing` | 1 | `gh` or the harness (`arg`) missing |
| `family_table_refused` | 1 | the family table of the installed KP (5.12) |
| `gh_failed` | 1 | `gh api …/files` |
| `checkout_missing`, `repo_mismatch`, `ref_mismatch` | 2 | grounding (the codes of `GroundingCheck`; a SHA that is not the PR head is `ref_mismatch`) |
| `prep_failed` | 1 | `kp-diff-prep`, temporary files, the base diff |
| `stage1_failed` | 1 | a `kp-code-review` failed (`kp-alvo-falhou` of the pipeline) |
| `tier0_required` | 1 | `KP_REVIEW_CLJ_REQUIRED=1` where the tier-0 is unavailable |
| `diff_unavailable` | 1 | the PR diff after the tier-0 |
| `unclassified` | 1 or 2 | any other exit before stage 2 |

**Run log** (`--log-dir DIR`, `schemas/kp-phased-run-log.v1.schema.json`). The directory must
exist and be a real directory (a link is refused); the KP creates
`DIR/kp-review-phased-<yyyymmdd>T<hhnnss>Z-p<pid>.jsonl` (UTC start, `O_EXCL`, `O_NOFOLLOW`, `0600`)
and prints `kp-review-phased: log=<path>` on stderr. An unusable `--log-dir` is the refusal
`usage_error arg=--log-dir` (exit 2, no log); outside UNIX, the same. One JSON line per event, ASCII
only, written with one `write` as soon as the event ends (a KP killed by `timeout` leaves what it
did): `start` (`at`, `entry`, `pid`), `call` with `kind: tool` (every process: `stage` `prep`,
`stage1`, `tier0` or `stage2`, `cmd`, `exit`, `ms`, `result`, `reason`) or `kind: model` (every
ladder tier tried or skipped: `stage`, `tier`, `profile`, `transport`, `ms`, `result` `ok`,
`invalid`, `failed` or `skipped`, `reason`; with `exec` also `cmd` and `exit`), `tier0` (`state`,
`cause`, `ms`) and a last `outcome` (`exit`, `refused` and either `reason`/`arg` or `status`,
`conclusive`, `reason`, `reasons`, `tier0`). A log without `outcome` is a process that died.
`cmd` is an allowlist, never the argv: the base name of the executable, option names
(`--opt=<v>`), the 2nd and 3rd elements when they are subcommands, `<v>` for anything else. No
stdin, output, error text, environment or prompt reaches the log. A write that fails in the middle
is one stderr line (`kp-review-phased: log indisponível: <motivo>`) and the log stops; the run does
not change. `kp-phased-report-validate --log <file>` checks a log.

## Autodiagnosis history (keen-platypus#499)

Every run that computes an `outcome` appends one line to a local history:
`{"v":1,"at":"<UTC>","mode":"pr|base","repo":"<owner/repo or empty>","conclusive":<bool>,"reason":<enum or null>}`.
Nothing else: no PR text, no model text, no path. Since keen-platypus#553, a run cut by the budget or
by the per-call cap also has `"budget_s":<int>` and `"top_call":{…}`, the object of `budget.top_call`;
`v` stays 1, and older lines stay valid. The file is
`KP_REVIEW_PHASED_HISTORY` (`off` turns history and autodiagnosis off), default
`${XDG_STATE_HOME:-$HOME/.local/state}/kp/review-phased-history.jsonl`, one per user and machine.
Directories are created `0700`, the file `0600`, opened with `O_NOFOLLOW` (a link is refused) and
written in one `write`; past 1 MiB it is renamed to `<file>.1`. When the last
`KP_REVIEW_PHASED_CHRONIC_N` lines (2..50, default 3) are valid, not conclusive and for the same
reason, the stdout gets `- autodiagnóstico: inconclusivo crônico: <reason> nas últimas <N>
rodadas; causa provável: <hint>` and `outcome.chronic` is `{runs, reason, hint}`. It only
informs: nothing runs again, `status` and the exit code do not change. Any history failure is
one stderr line (`histórico do autodiagnóstico indisponível: <motivo>`) and no autodiagnosis.
The lines of runs closed by the tier-0 (`llm_not_run`) stay in the history but neither count nor
break the sequence: the last N lines are the last N valid ones without them, and a `llm_not_run`
run never fires the warning (5.27). The tier-0 state is never a reason, so a machine without the
subscription records `"conclusive":true` on clean runs. Outside UNIX the history is off in
silence, as with `off`. Refusals write no line.

## Encoding

The file is ASCII only: every non-ASCII character is a `\uXXXX` escape (a surrogate pair above
U+FFFF) written from the UTF-8 bytes, so it is valid UTF-8 whatever the locale or the input.
A byte sequence that is not UTF-8 at the source (a model answer, a git path) becomes one
character, never an invalid byte. Read it with a JSON decoder, not with `grep` on accented text.
The `kp-code-review-pr-comment` body is UTF-8 with the texts of the report.

## Claim row

Each claim includes `severity` (`HIGH` / `MEDIUM` / `LOW`), `file`, `line`, `in_diff`,
`verdict` (`confirmed` / `refuted` / `unverified`), text fields, and the `tier` /
`profile` that produced the verdict.

## Validation

- JSON Schema: `schemas/kp-phased-review-report.v1.schema.json`
- Go: `go/kpreview` — `ValidatePhasedReviewReport` and enum parity tests;
  `go/kpreview/cmd/kp-phased-report-validate <file>` decodes with unknown fields refused, then
  validates (exit 0 and `ok`, 1 invalid, 2 unreadable). Test entry point only, not shipped.
- FPC: `BuildPhasedReviewReportJSON` unit tests in `fpc/tests/testkpreviewphased.pas`

## Consumers

- **`kp-tui`** (strong PR / `--base`): passes `--json-out` to a private temp file, renders the
  result view from JSON, and drives `kp-code-review-pr-comment --from-report` for opt-in posting
  (`docs/USAGE.md` §2).
- **`kp-code-review-pr-comment`**: `--from-report PATH --finding ID` (inline) or `--summary`;
  `--dry-run` prints `TARGET:` and `BODY:` without calling `gh`. Repo and PR always come from the
  report fields.
