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

## Claim row

Each claim includes `severity` (`HIGH` / `MEDIUM` / `LOW`), `file`, `line`, `in_diff`,
`verdict` (`confirmed` / `refuted` / `unverified`), text fields, and the `tier` /
`profile` that produced the verdict.

## Validation

- JSON Schema: `schemas/kp-phased-review-report.v1.schema.json`
- Go: `go/kpreview` — `ValidatePhasedReviewReport` and enum parity tests
- FPC: `BuildPhasedReviewReportJSON` unit tests in `fpc/tests/testkpreviewphased.pas`

## Consumers

- **`kp-tui`** (strong PR / `--base`): passes `--json-out` to a private temp file, renders the
  result view from JSON, and drives `kp-code-review-pr-comment --from-report` for opt-in posting
  (`docs/USAGE.md` §2).
- **`kp-code-review-pr-comment`**: `--from-report PATH --finding ID` (inline) or `--summary`;
  `--dry-run` prints `TARGET:` and `BODY:` without calling `gh`. Repo and PR always come from the
  report fields.
