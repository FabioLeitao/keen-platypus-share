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
| `counters` | Files, claim counts, cap skips. Optional `format_errors` counts candidates or verdict answers that missed the contract. |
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
  `code` is `lockfile`, `binary`, `max_file_bytes` (`KP_REVIEW_PHASED_MAX_FILE_BYTES`) or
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
