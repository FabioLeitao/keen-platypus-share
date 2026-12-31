# Code-security run receipt and finding schema (v1)

**Português (Brasil):** [RECEIPT_SCHEMA.pt_BR.md](RECEIPT_SCHEMA.pt_BR.md)

This page describes the JSON contracts enforced by `schemas/kp-run-receipt.v1.schema.json`,
`schemas/kp-finding.v1.schema.json`, and the Go library `go/kpreceipt`. The Go validator is
**normative** and must be **at least as strict** as the JSON Schema for structural rules (unknown
fields, required keys, enums, bounds) plus the semantic rules below (schema-only consumers will not
see explicit codes such as `ErrNewerMinor`). Validate a file with `kp-receipt-validate <file|->` (see
`kp-receipt-validate(1)`).

## Strict decoding

Before semantic checks, `go/kpreceipt` applies fail-closed JSON rules that a typical schema-only
validator may miss:

- **Duplicate keys** at any object depth are rejected (Go’s default `encoding/json` last-wins behavior
  is not used for security receipts). Keys that differ only by letter case count as duplicates.
- **Case-sensitive keys**: every object key must match the schema spelling exactly (for example
  `findings`, not `Findings`); wrong-case keys are rejected even when `encoding/json` would accept them.
- **Trailing data** after the first top-level JSON value is rejected; trailing whitespace is allowed.
- **Required keys** must be present and non-null where the schema declares `required` (including
  `findings`, which must be a JSON array and may be empty).
- **`schema_version`** must match the canonical grammar
  `^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?$` (no sign, no surrounding spaces, no leading zeros such as
  `01` or `1.00`).

## Text hygiene

Many receipt strings originate from the **scanned repository** (paths, rule ids, severities) and are
shown in PR comments, terminals, and dedupe keys. `go/kpreceipt` classifies every string field and
rejects Trojan Source / escape characters before semantic validation:

| Class | Fields (examples) | Rules |
| --- | --- | --- |
| **Identifier** | `repo`, `mission`, `scope`, `tools[].name`, `rule_id`, `tool_severity`, egress/model/harness metadata, `signal_ids`, digests, timestamps | Printable ASCII only (`U+0020`–`U+007E`; tool versions may contain spaces). Rejects Unicode **Cf/Co/Cs/Zl/Zp**, tag characters (`U+E0000`–`U+E007F`), variation selectors (`U+FE00`–`U+FE0F`, `U+E0100`–`U+E01EF`), controls, bidi controls/format marks, and `U+2028`/`U+2029`. Homoglyphs and other confusable characters are **not** detected (out of scope). |
| **Repo-relative path** | `findings[].location.path` | No invisibles (same set as above). Non-ASCII letters and symbols allowed (for example `docs/ção/arquivo.go`). Canonical segments: no `//`, no `.` segment, no trailing `/`, no leading `/`, no backslashes, drive letters, or `..` segments. |
| **Tool path** | `tools[].path` | Same invisible-character rejection; **absolute** path per `isAbsoluteToolPath` (POSIX `/…`, Windows drive, or UNC). No `..` segment; must name a file (not `/`, `C:\`, or `\\host\share` alone); no trailing `/` or `\`. |
| **Free text** | *(none in v1 receipt/finding structs today)* | If added later: only `\n` and `\t` are allowed among controls; all other controls and bidi marks are rejected. |

`tools[].name` and `findings[].tool` also match the grammar `[a-z0-9][a-z0-9._-]*` (lowercase adapter
ids only; duplicate names after case-folding are rejected).

## Rules only the Go validator enforces

Third-party JSON Schema validators are useful but **not equivalent** to `kp-receipt-validate` /
`go/kpreceipt.ParseRunReceipt`. The Go validator additionally requires:

| Rule | Notes |
| --- | --- |
| Strict JSON decoding | Duplicate keys, trailing data, required non-null keys (see above). |
| Text hygiene | Control/bidi rejection and canonical path segments (see above). |
| `location.snapshot_sha` | Must equal `base_sha` or `head_sha`. |
| `timings` | RFC3339 UTC with `Z` suffix; `finished_at` ≥ `started_at`. |
| `tools[].path` | When present, must be **absolute** (POSIX `/…`, Windows drive, or UNC). |
| Findings vs coverage | A finding may reference only a tool with `coverage: completed`; `failed` tools never yield findings. |
| Version gates | Optional fields (`harness`, `tools[].digest`, `tools[].signal_ids`, …) rejected below their introducing minor. |
| Verdict semantics | `Verdict()` / incomplete inventory rules (see below). |

## `schema_version` and validator compatibility

- `"1"` and `"1.0"` are equivalent. Validators advertise the highest **minor** they accept
  (`go/kpreceipt.ReceiptSupportedMinor`).
- Spellings must satisfy the canonical grammar above (for example `+1`, ` 1`, and `01` are rejected).
- Same major, receipt minor **≤** supported minor: validate (unknown fields at that version are still
  **rejected** — fail-closed).
- Same major, receipt minor **>** supported minor: `kp-receipt-validate` prints `newer_minor` on stderr and
  exits **3** (`ErrNewerMinor` in Go).
- Different major: `unsupported_major` on stderr, exit **3** (`ErrUnsupportedMajor`).
- Other invalid input: exit **1**.

## Run receipt (required fields)

| Field | Meaning |
| --- | --- |
| `schema_version` | Canonical `MAJOR` or `MAJOR.MINOR` (`"1"` means `1.0`). |
| `repo`, `mission` | Repository id and mission id for the run. |
| `base_sha`, `head_sha` | Immutable snapshot refs (40- or 64-char lowercase hex). |
| `scope` | Non-empty label for what was scanned (for example `diff`). |
| `tools[]` | Per-tool name, version, optional **absolute** `path`, and `coverage` (see below). |
| `egress` | Policy state and provider metadata — never payload content. |
| `instructions_digest` | SHA-256 hex digest of the instruction bundle used. |
| `timings` | `started_at`, `finished_at` (RFC3339 UTC with `Z` suffix), optional `duration_ms` ≥ 0; `finished_at` ≥ `started_at`. |
| `findings[]` | Normalized findings (may be empty). |

Free-text string fields are bounded in schema and in `go/kpreceipt` (for example `repo` ≤ 512,
`mission` ≤ 64, `tools[].name` ≤ 128, finding `location.path` ≤ 4096).

### Optional v1.0 fields (counts/digests only)

| Field | Meaning |
| --- | --- |
| `model` | `requested` and `effective` model ids when they differ. |
| `usage` | Token counts: `input`, `output`, `cached` (each ≥ 0 when present). |
| `claims_dropped` | `count` (≥ 0) and `reasons_digest` when claims were dropped. |

### Optional v1.1 identity fields (`schema_version` ≥ `1.1`)

| Field | Meaning |
| --- | --- |
| `tools[].digest` | SHA-256 hex of the **executed** adapter binary (host path), not project code. |
| `harness` | `{name, version, mode, profile}` — bounded strings identifying the harness run. |

Emit `schema_version` `1.1` (or higher within the supported minor) when using these fields. At `1.0`,
`kp-receipt-validate` rejects `harness` and `tools[].digest` even though the keys are known to newer
validators.

### Optional v1.2 fields (`schema_version` ≥ `1.2`)

| Field | Meaning |
| --- | --- |
| `tools[].signal_ids` | Inventory signal ids that motivated this adapter (bounded strings; #232 tool-plan traceability). |
| `inventory_digest` | SHA-256 hex of `kp-inventory` **tree + signals** (`digest_tree_signals`); host-independent. |
| `inventory_truncated` | `true` when the inventory walk hit provisional caps (`tree.scan.truncated`). **`Verdict()` is `incomplete`** while this is true (partial coverage; not silent). |

Emit `schema_version` `1.2` when using `signal_ids`, `inventory_digest`, or `inventory_truncated`.
At `1.0` / `1.1`, `kp-receipt-validate` rejects those fields (same style of error as
`tools[].signal_ids`).

### Coverage value `not_configured` (`schema_version` ≥ `1.6`)

`tools[].coverage` may be `not_configured` only when the receipt minor is at least 6. A receipt at
`1.5` or lower that uses this value is invalid (`tools[i].coverage not_configured requires schema_version >= 1.6`).
The value means the tool did not run because the operator has not supplied a verified rules bundle.
It is not `failed`, it does not yield findings, and `Verdict()` stays `incomplete`. Emit `1.6` only
when some tool uses this value. Otherwise keep the lower minor the rest of the receipt needs
(`1.5` when `run_id` is present and no tool is `not_configured`). A `1.6` receipt includes `run_id`: every minor at or above 5 requires it.

### Historical gitleaks hit (`schema_version` ≥ `1.7`)

`findings[].commit` is the full 40- or 64-character lowercase commit SHA from a gitleaks `git` hit.
`findings[].exists_at_head` is a boolean. Both appear together, and only when `commit` is present.
A working-tree hit omits both. The short commit shown in reports is a 12-character display prefix of
`commit`, not a second stored field. `location.snapshot_sha` remains the scanned HEAD.

`exists_at_head` records whether `location.path` exists at that scanned HEAD (`git cat-file -e` through
`kpgit`, one `sha:path` argument). **`history only` does not mean the secret is safe.** A secret removed
from HEAD stays exposed in git history and must be rotated. The flag does not say the secret is still
on that line.

A receipt at `1.6` or lower that sets either field is invalid. A `1.6` receipt that omits both stays
valid. Emit `1.7` only when some finding carries these fields. `run_id` is set whenever the content
minimum is at least `1.5`.

### Inventory truncation reason (`schema_version` ≥ `1.8`)

`inventory_truncation` is present only when `inventory_truncated` is true. It records `reasons`
(`file_bytes`, `file_count`, or both) and the caps that fired (`max_file_bytes`, `max_files`).
`file_bytes` means one regular file exceeded the read cap and the walk continued. `file_count`
means the walk stopped at the file cap. `Verdict()` stays `incomplete`. `kp-code-security` repeats
the same reason on stderr. A receipt at `1.7` or lower that includes the object is invalid. A
`1.7` receipt that only sets `inventory_truncated` stays valid. Emit `1.8` only when the object is
present.

### Candidate reason (`schema_version` ≥ `1.9`)

`findings[].candidate_reason` records why `--validate-candidates` dismissed a finding or left it
`inconclusive`. The text is printable ASCII and does not include the matched line or a secret.
`dismissed` stays on the receipt and stays out of `ActiveFindings()`. A receipt at `1.8` or lower
that sets the field is invalid. A dismissed finding that omits the field stays valid. Emit `1.9`
only when some finding carries the field. `confirmed` still requires a `deterministic` or `human`
confirmation. An LLM-only confirmation does not confirm a finding.

Internal consumers of `ReceiptSupportedMinor` / `ParseRunReceipt` accept `1.9` with this bump:
`go/kpreceipt`, `go/kp-receipt-validate`, `kp-code-security` (run and report), and `go/kpreport`.
`kp-sage-triage`, the TUI, and `kp-lynx-query` do not parse `kp-run-receipt`. The phased-review report
is a separate schema. No extra rollout is required for those callers.

### Reserved for a later minor version (not in v1.0 / v1.1 yet)

Do not emit until a future minor bump documents them:

| Planned field | Notes |
| --- | --- |
| Per-call **egress record** (#240) | `{provider, model requested/effective, tier, consent origin (flag\|env), payload SHA-256, byte count}` — metadata only. |
| **context_pressure** (C10.2) | Plan hook for context budget signals. |
| **estimated cost** | Integer micro-USD or decimal string — never a JSON float. |
| **human decision receipt** (C11.8) | Structured HITL outcome separate from findings. |

## Coverage states (`tools[].coverage`)

| State | Meaning |
| --- | --- |
| `not_applicable` | Inventory shows nothing for this tool to analyze. |
| `not_installed` | Applicable but the tool is absent (never auto-installed). |
| `not_authorized` | Blocked by policy or missing consent. |
| `failed` | Ran and errored — never produces a finding and never implies “clean”. |
| `not_configured` | Applicable, but the operator has not supplied a verified rules bundle (`schema_version` ≥ `1.6`). Not a tool failure and never a finding. Finish semgrep coverage with `kp-code-security --offline-bundle` (operator bundle; `MANIFEST.sha256` is verified). Rules that ship in the target repository are not an equivalent path: they are trustworthy only when the operator trusts that repository. A hostile repository can ship empty rules and look complete. |
| `completed` | Ran to completion; results are valid for its scope. |

`tools[].version` is required when coverage is `completed` or `failed` (the tool ran). It may be empty
for `not_installed`, `not_authorized`, `not_applicable`, or `not_configured`.

### Coverage rows without an adapter

`kp-code-security` adds these `tools[]` rows from the inventory. They use existing fields only
(`coverage_reason` and `module`, `schema_version` ≥ `1.4`), so there is no new minor.

| Row | Coverage | Meaning |
| --- | --- | --- |
| `kp-base-image-eol` | `not_run` | A Dockerfile `FROM` names a base image past end of life. `coverage_reason` starts with `advisory data may be incomplete: base image EOL`. **`Verdict()` is `incomplete`, never `clean`** (#443). |
| `kp-base-image-eol` | `not_applicable` | No EOL image was found, but some image could not be judged, or the EOL table is stale. The reason says which. The verdict does not change. |
| `kp-language-coverage` | `not_applicable` | Source files of the listed languages were seen by extension, with no inventory signal (#442). The verdict does not change. |

`tools[].version` of `kp-base-image-eol` is the day the EOL table was last checked. No row is written
when there is nothing to declare. `report.md` and `report.sarif` repeat each row in English and pt-BR.
Rules and limits: [CODE_SECURITY_KNOWN_LIMITS.md](CODE_SECURITY_KNOWN_LIMITS.md) item 11.

## Egress (`egress`)

| State | Rules |
| --- | --- |
| `external_opt_in` | `provider`, `model`, and `tier` must each be non-empty. |
| `local_only`, `unavailable` | `provider`, `model`, and `tier` may be empty; non-empty values are recorded as-is. |

Consent origin and payload digest remain reserved for #240.

## Finding record (SARIF-compatible core)

Each finding includes `rule_id`, originating `tool`, `location` (`path` repo-relative POSIX,
`start_line`, `end_line`, `snapshot_sha`), `tool_severity`, and `candidate_state` (`suspected`,
`validating`, `confirmed`, `dismissed`, `inconclusive`).

**Location path (OS-independent):** must not start with `/`, must not contain `\`, must not use a
drive-letter prefix (`C:/…`), and must not contain a `..` **path segment** (`a/../b` is rejected;
`a..b.go` is allowed).

**Snapshot ref:** `location.snapshot_sha` must equal the receipt’s `head_sha` (head snapshot) or
`base_sha` (baseline).

**Candidate states and verdict:** `dismissed` findings stay on the receipt for audit but do not make
the verdict `findings`. `suspected`, `validating`, `confirmed`, and `inconclusive` are **active** for
`Verdict()` / `HasFindings()`. `len(findings)` counts every stored row, including dismissed.

**Confirmation provenance (#239, not enforced here):** future work will record who confirmed a finding
(`deterministic` \| `human` \| `llm`) and refuse `candidate_state: confirmed` when only an LLM source is
present. `kp-receipt-validate` does **not** enforce that rule yet; **`confirmed` is not trustworthy**
without provenance.

## Validator invariants

1. A finding may cite only a tool whose coverage is `completed`.
2. A tool with coverage `failed` never yields a finding.
3. Zero findings still requires an explicit `tools[]` list with per-tool coverage.
4. When present, `tools[].path` must be absolute using OS-independent rules: leading `/`, Windows
   `X:\` or `X:/`, or UNC `\\` — not repo-relative paths (so the same receipt validates the same on
   Linux and Windows).

**Export rule for `tools[].path`:** publish **basename only** (or omit `path`). `tools[].digest` hashes
the **binary bytes**, never the path; hashing a path that contains a username is dictionary-attackable.

Egress objects reject unknown keys (for example `content`) so payload bodies never appear on the receipt.

## Verdict semantics

Run status is **computed** by `Verdict()` from coverage, **active** findings, `claims_dropped`, and
`inventory_truncated` — it is never stored on the receipt JSON.

`Verdict()` (and the `verdict` field from `kp-receipt-validate`) applies a **fail-closed** rule:
**`incomplete` wins over `findings`**. If any applicable tool is `failed`, `not_installed`,
`not_authorized`, or `not_configured`, or `claims_dropped.count > 0`, or `inventory_truncated` is
true, the verdict is `incomplete` even when findings are present. `not_configured` is a missing
operator bundle, not a tool crash.

**Clean requires a run:** verdict `clean` needs at least one tool with coverage `completed` and zero
**active** findings. A receipt whose tools are all `not_applicable` with zero findings is `incomplete`,
not `clean`.

Use the orthogonal accessors so consumers do not lose signal:

| Accessor | Meaning |
| --- | --- |
| `Complete()` | Every applicable tool reached `completed` or `not_applicable`, and no claims were dropped. **Vacuously true** when every tool is `not_applicable` (nothing ran). |
| `ActiveFindings()` | Findings that are not `dismissed` and not declared-synthetic privacy hits (`tool` `data-boar`, `rule_id` `boar/*` with `.synthetic` suffix, #235). |
| `HasFindings()` | `len(ActiveFindings()) > 0`. |

Example: findings from a completed scanner plus a failed adapter → `Verdict()` = `incomplete`,
`Complete()` = false, `HasFindings()` = true.

### `kp-receipt-validate` stdout JSON

On success (exit 0), stdout is one JSON object:

| Field | Meaning |
| --- | --- |
| `valid` | Always `true` on exit 0. |
| `verdict` | `Verdict()` string (`clean`, `findings`, `incomplete`). **Gate automation on this field**, not on `no_tool_failed` alone. |
| `no_tool_failed` | Same boolean as `Complete()` (renamed for honesty: `true` does not mean a scan ran). |
| `has_findings` | `HasFindings()` (active, non-dismissed findings). |
| `active_findings` | `len(ActiveFindings())`. |
| `total_findings` | `len(findings)` including `dismissed` rows kept for audit. |

## See also

- JSON Schemas under `schemas/`
- Golden examples under `go/kpreceipt/testdata/`
- [RELEASE_PROVENANCE.md](RELEASE_PROVENANCE.md) for build and SBOM context
