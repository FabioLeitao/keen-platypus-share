# Keen Platypus usage

**Português (Brasil):** [USAGE.pt_BR.md](USAGE.pt_BR.md)

Operator guide for the **security-recon TUI** and the **CLI wrappers**. Keen Platypus (KP) is a
local DevSecOps sidecar: authorized single-host recon, deterministic evidence, then LLM
correlation. It is **not** a web API, dashboard, or multi-tenant scanner.

Install and toolchain details: [TECH_GUIDE.md](TECH_GUIDE.md). Failure modes:
[TROUBLESHOOTING.md](TROUBLESHOOTING.md). How to install KP itself:
[deploy/DEPLOY.md](deploy/DEPLOY.md). Human setup notes: [`SETUP.md`](../SETUP.md) (*pair pending*).
Copy-paste mission: [`QUICKSTART.md`](../QUICKSTART.md) (*pair pending*). Agent contract:
[`skills/security-recon/SKILL.md`](../skills/security-recon/SKILL.md).
Security argument (trust boundaries, Saltzer & Schroeder, OWASP/CWE): [ASSURANCE_CASE.md](ASSURANCE_CASE.md).

Human docs use English canonical plus `*.pt_BR.md` mirrors per
[ADR-0011](adr/ADR-0011-documentation-policy-bilingual.md) (Proposed). Runtime agent files
(`AGENTS.md`, `skills/*/SKILL.md`) stay English-only per [ADR-0007](adr/ADR-0007-runtime-docs-english-only.md).

---

## 1. How you actually invoke KP (after #138)

Python is a **thin dispatcher** ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)
item 2): locate the native binary for this OS/arch and `subprocess.run` it. **Mission logic
never lives in Python.**

| How you installed                    | What you type                                                                                                                                                                                                                              |
| -----------------                    | -------------                                                                                                                                                                                                                              |
| `pipx install ./pywrap` from a clone | `kp-recon`, `kp-tui`, `kp-health`, … (console scripts)                                                                                                                                                                                     |
| Working from a git checkout          | `bin/kp-recon`, `bin/kp-health`, … — **Python shims** to compiled natives. **TUI:** no `bin/kp-tui`; after `./scripts/build-operator-native.sh` run **`./tui/kp-tui`**, or use the pipx/console `kp-tui` entry (dispatcher → `tui/kp-tui`) |

Manual pages and Bash completion (issue **#199**): [man/README.md](man/README.md). Every
`[project.scripts]` name has `docs/man/<name>.1`. The only man 5 page is `kp-license.5` (real JWT
path). There is no invented `kp.conf`.

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs${MANPATH:+:$MANPATH}" man kp-vuln-scan
source contrib/bash-completion/keen-platypus
```

Completion covers flags and enumerated values (`--scope diff|full`). It does **not** complete
hostnames, IPs, CIDR, or URL targets. `kp-vuln-scan` still accepts **one hostname or IP**.

Cutover tools (Python shim → compiled native):

| Command                     | Native implementation                                                               |
| -------                     | ---------------------                                                               |
| `kp-recon`                  | Go (`go/kp-recon/`)                                                                 |
| `kp-layer-c`                | Go (`go/kp-layer-c/`)                                                               |
| `kp-redact`                 | Go (`go/kp-redact/`)                                                                |
| `kp-notify-webhook`         | Rust (`rust/kp-notify-webhook/`)                                                    |
| `kp-notify-signal`          | Rust (`rust/kp-notify-signal/`)                                                     |
| `kp-otel`                   | Rust (`rust/kp-otel/`)                                                              |
| `kp-health`                 | FPC (`fpc/kp-health/`)                                                              |
| `kp-harness-setup`          | FPC (`fpc/kp-harness-setup/`)                                                       |
| `zero-review`               | Retired. Prints the phased command and exits 2 (keen-platypus#390).         |
| `kp-layer-a`                | FPC (`fpc/kp-layer-a/`)                                                             |
| `kp-stage45`                | FPC (`fpc/kp-stage45/`)                                                             |
| `kp-passive-recon`          | FPC (`fpc/kp-passive-recon/`)                                                       |
| `kp-deep-test`              | FPC (`fpc/kp-deep-test/`)                                                           |
| `kp-sage-triage`            | FPC (`fpc/kp-sage-triage/`)                                                         |
| `kp-lynx-query`             | FPC (`fpc/kp-lynx-query/`)                                                          |
| `kp-review`                 | Same phased ladder as `kp-review-phased`. A bare path is refused (keen-platypus#390). |
| `kp-review-phased`          | FPC (`fpc/kp-review-phased/`)                                                       |
| `kp-recon-export`           | FPC (`fpc/kp-recon-export/`)                                                        |
| `kp-recon-export-audience`  | FPC (`fpc/kp-recon-export-audience/`)                                               |
| `kp-code-review`            | FPC (`fpc/kp-code-review/`)                                                         |
| `kp-code-review-pr-comment` | FPC (`fpc/kp-code-review-pr-comment/`)                                              |
| `kp-cred-check`             | Go (`go/kp-cred-check/`)                                                            |
| `kp-publish`                | Go (`go/kp-publish/`)                                                               |
| `kp-validate`               | FPC (`fpc/kp-validate/`)                                                            |
| `kp-validate-phased`        | FPC (`fpc/kp-review-phased/`, same binary as `kp-review-phased`; argv selects mode) |
| `kp-vuln-scan`              | Go (`go/kp-vuln-scan/`)                                                             |
| `kp-template-scan`          | Go (`go/kp-template-scan/`)                                                         |
| `kp-cve-lookup`             | Go (`go/kp-cve-lookup/`)                                                            |
| `kp-stage4`                 | Go (`go/kp-stage4/`)                                                                |
| `kp-license-check`          | Go (`go/kp-license-check/`)                                                         |
| `kp-receipt-validate`       | Go (`go/kp-receipt-validate/`)                                                      |
| `kp-inventory`              | Go (`go/kp-inventory/`)                                                             |
| `kp-baseline`               | Go (`go/kp-baseline/cmd/kp-baseline/`)                                              |
| `kp-code-security`          | Go (`go/kp-code-security/cmd/kp-code-security/`)                                     |
| `kp-tui`                    | Go TUI (`tui/`)                                                                     |

From a checkout, compile natives before the shims can run:

```bash
./scripts/build-operator-native.sh   # preferred: clean PATH + Go/FPC/Rust + tui/kp-tui
# or: ./scripts/build-native-bins.sh
```

`build-native-bins.sh` (and `build-operator-native.sh`, which calls it) writes
`bin/.kp-build-stamp` — a small JSON sidecar (not committed) with the git commit the natives
were built from, a `dirty` flag, and (stamp **v2**) a `binaries` list: each entry has `name`,
repo-relative `path`, `sha256` of that file, and `sources` (directories whose changes should
trigger a stale warning — e.g. all of `go/` for Go natives, `fpc/<tool>/` plus `fpc/common` for
FPC). Rebuild after you change code under those paths. A bare `--version` on each
native from that script prints `kp-build <commit> dirty=<true|false>`.
A build that did not run the script prints `kp-build unknown dirty=unknown`.
`kp-cve-lookup --version VER` stays a product version.

When a checkout runs `bin/kp-*`, the Python dispatcher may print **one** stderr line per process
if stamp v2 shows source changes since the stamp commit: `kp: aviso: <tool> pode estar
defasado…; rode scripts/build-native-bins.sh`. Set `KP_NO_STALE_WARN=1` to silence it. Pipx
bundles and v1 stamps (commit/dirty only) do not get this warning.

Override the binary the shim uses with `KP_NATIVE_BIN=/path/to/binary` (absolute and executable, see §8). Optional umbrella:
`kp kp-recon 127.0.0.1` (pipx `kp` entry).

Do **not** document “run the old bash `bin/kp-recon`”. That path is gone.

### Code-security baseline (target repository)

Triaged finding fingerprints and time-bounded suppressions live in the **scanned** repository (not in the KP product repo), by convention:

- `.kp/code-security/baseline.json`
- `.kp/code-security/suppressions.json`

`kp-baseline` validates those files, classifies a run’s findings as new / existing / suppressed / expired suppression (inject time with `--now` for tests), and **`freeze`** merges findings into a baseline file only when the operator runs it (`--force` to merge into an existing file). It does not run during scans, does not call `git`, and is unrelated to phased PR **`CompareBaselineReport`** (#212). Fingerprints use `tool` + `rule_id` + normalized repo-relative path (line numbers excluded); v1 may merge distinct symbols that share the same rule and path. JSON keys in baseline and suppression files are **case-sensitive**; a key that differs only by case from the schema spelling is rejected.

```bash
kp-baseline validate .kp/code-security/baseline.json
kp-baseline classify --baseline .kp/code-security/baseline.json \
  --suppressions .kp/code-security/suppressions.json --findings run-findings.json
kp-baseline freeze --findings run-findings.json --out .kp/code-security/baseline.json
```

#### Suppression validity cap (`max_suppression_days`, #271-C)

Each suppression entry must include `expires_at` (UTC). Entries whose `expires_at` is **more than
`max_suppression_days` after classify time** are not applied: the finding stays visible, and classify
lists the entry under `beyond_horizon_suppressions` in JSON (with `days_over_cap`) and exits **1**
with `beyond_horizon_suppression_count` on stderr. Expired entries behave as before.

The cap defaults to **365** days when `.kp/code-security/policy.json` omits the field. Allowed range:
**1–3650**. Set one integer in policy:

```json
{
  "schema_version": "1",
  "mode": "advisory",
  "baseline_path": ".kp/code-security/baseline.json",
  "suppressions_path": ".kp/code-security/suppressions.json",
  "max_suppression_days": 365
}
```

`kp-baseline validate` on a suppressions file applies the same horizon (via `--root` / `--policy` or
`--max-suppression-days`). That prevents landing a suppression that classify would ignore (for example
`expires_at` far in the future). **`freeze` only writes baseline**, not suppressions; editors land
suppressions through a normal PR to `suppressions.json`.

**Renewal:** extend a suppression by editing `expires_at` in a dedicated PR. Under trust model B, the
new expiry applies only after that change is on the integration branch (trusted ref), not from a
feature PR head alone.

#### Candidate validation (`--validate-candidates`, #239)

By default, scanner adapters leave findings in `suspected`. Opt in with:

```bash
kp-code-security run --root /path/to/repo --out ./kp-out --validate-candidates
```

When enabled, `kp-code-security` runs the `kpcandidate` validator chain **after** adapters and
**before** receipt validation. Each finding moves `suspected` → `validating` → (`confirmed` |
`dismissed` | `inconclusive`). The receipt bumps to schema **1.3**, adds `candidates_summary`, and
may attach `confirmations[]` on confirmed rows (deterministic or human only).

| State | Operator meaning |
| --- | --- |
| `suspected` | Scanner signal only; not validated in this run (flag off or skipped). |
| `validating` | Transient while checks run (not written to final receipt). |
| `confirmed` | Deterministic evidence on the receipt; never from LLM alone. |
| `dismissed` | Refuted or baseline/suppression path; excluded from active gate counts. |
| `inconclusive` | **HITL** — insufficient evidence, safe repro disabled, or attempts exhausted; still an active finding in advisory mode. |

At most **three recorded attempts per prescribed tool** per candidate. Validators read the **working
tree** at `--root` unless you pass `--base` (trust model B): policy/baseline/suppressions already
honour the base ref when configured; candidate validators do **not** yet re-read repo files from the
base ref alone (#271 (dev repo issues #271)).

### Trust model B — repo config from the base (#271)

For **untrusted changes** (for example a pull request), KP treats scanner configuration and ignore
files as trustworthy only when they come from the **merge base** (the trusted ref), not from the PR
head. Changes on the head that would silence findings are not applied silently; they surface as their
own findings (`kp/kp-config-changed`, `kp/scanner-config-changed`, or `kp/suppression-marker-added`
via `kp-config-guard`) or are ignored when classifying against baseline/suppressions.

**Operators reviewing a change:** use `kp-review-phased --base <ref>` (local pre-PR) or ensure the
pipeline passes that base ref as `--trusted-ref` to `kp-baseline classify` / `freeze` and reads
`policy.json` from the base when running `kp-code-security` with `--base`. The `--base` receipt from
phased review includes trust-model findings when `.kp/code-security/*` or other catalog paths change
in the diff.

**Contributors:** a suppression or baseline row you add only on the PR branch is **not** applied during
trusted review. To add a legitimate suppression, land it on the integration branch first (a small PR
that only updates `.kp/code-security/suppressions.json` or baseline), then open your feature PR on top.

Files in the **scanned repository** covered by this model today:

- `.kp/code-security/baseline.json`
- `.kp/code-security/suppressions.json`
- `.kp/code-security/policy.json`
- `.kp-synthetic-data` (Data Boar privacy adapter — declared synthetic paths, #235)
- `ruff.toml`, `.ruff.toml`, and `pyproject.toml` when it contains `[tool.ruff]`
  or `[tool.ruff.lint]`.
  With a base ref, ruff receives that file as `--config`. ruff 0.16 rejects
  `--isolated` together with `--config`, so `--isolated` is used only when the
  base ref has no ruff file. A `ruff.toml` that exists only on the PR head is
  not the file ruff reads.
- Other scanners: what each one was measured to load from the tree is in
  [SCANNER_CONFIG_LOAD.md](SCANNER_CONFIG_LOAD.md)
  ([pt-BR](SCANNER_CONFIG_LOAD.pt_BR.md)).
  With a base ref, shellcheck gets `--rcfile` or `--norc`, and bandit gets
  `--ini` from that commit. A `.shellcheckrc` or `.bandit` that exists only
  on the PR head is not the file those tools read. Gitleaks gets `-c` and
  `-i` from that commit and scans a bare clone, so a `.gitleaks.toml` or
  `.gitleaksignore` that exists only on the PR head is not the file it
  reads. Semgrep ignores `.semgrepignore` in the tree and applies the
  positive patterns from the base file. osv-scanner gets `--config` and grype
  gets `-c` from that commit. An `osv-scanner.toml` or `.grype.yaml` that
  exists only on the PR head is not the file those tools read.
  Zizmor gets `--config` of the base `zizmor.yml`, or `--no-config` when
  that commit has none. A `zizmor.yml` that exists only on the PR head is
  not the file zizmor reads. A `# zizmor: ignore[...]` comment stays in
  the workflow. Trivy gets `--config` and `--ignorefile` from that commit
  (an empty string when the commit has no file). Hadolint gets `--config`
  of the base file, or of `ignored: []`, and `--disable-ignore-pragma`.
  Kics gets `--exclude-gitignore`, and `--config` when the base commit has
  `kics-config.yaml` or `kics-config.json`. A `# kics-scan disable=` comment
  stays in the scanned file. oscap evaluates host SCAP content, not the PR
  tree. Lynis runs in a private empty directory, so a `custom.prf` in the PR
  tree is not on its profile search path. antq is
  absent here; its adapter passes `--reporter=json --no-changes` and no
  config path. Data Boar runs a config KP writes, and synthetic globs come
  from the base ref.

**Honest limits:**

- The **first PR** that introduces `.kp/code-security/` has no base version; trust-model reads treat
  missing files at the base as empty baseline / no suppressions / default policy.
- Pre-PR `kp-code-security` **without** `--base` still reads policy, baseline, and suppressions from
  the working tree (appropriate for your own checkout, not for judging someone else's PR).
- `kp-baseline classify` / `freeze` without `--trusted-ref` behave the same way; the flag is required
  for untrusted-change review.
- `kp-code-review --pr` (Pascal) uses those same base copies when the review arms
  trust. Semgrep still runs a registry pack (`p/rust`, `p/python`, or `p/default`,
  plus `p/secrets`) and adds `--x-ignore-semgrepignore-files` plus one `--exclude`
  per positive line of the base `.semgrepignore`. Gitleaks runs `git` in a bare
  clone with `-c` and `-i` from that commit, and only when
  `KP_CODE_REVIEW_GITLEAKS_JSON` is set. A binary whose `--help` does not list
  `git` does not fall back to `detect` in the worktree. If the base copy was
  not written, neither tool runs and the exit is failed. A direct
  `kp-code-review` without that trust env still reads the tree.

#### `.kp-synthetic-data` (privacy adapter)

At the repository root, a JSON **array of repo-relative slash paths** (no wildcards) declares files
whose Data Boar hits are operator-reviewed synthetic data:

```json
["testdata/kp235_probe.csv", "fixtures/synthetic/demo.csv"]
```

Rules (fail-closed — a bad manifest fails the adapter with `coverage: failed`, never silent ignore):

- At most **64** entries; each entry at most **256** bytes.
- Each path must be repo-relative (no leading `/`, no `..` segments).
- Each path must include a path segment exactly `testdata`, `fixtures`, or `seeds` (cannot cover
  production data directories).
- Wildcards (`*`, `**`) are rejected.

Matching uses slash-separated `path` semantics (portable across OSes). Matching findings stay on the
receipt for audit with `rule_id` `boar/<pattern>.synthetic` and `tool` `data-boar`; only those
privacy findings are excluded from `ActiveFindings()` / verdict gating (#235).

When a **trusted base ref** is configured, the manifest is read only from
`git show <base>:.kp-synthetic-data`; a missing file at the base means no declared synthetic paths.
The PR head copy is ignored for gating.

### `kp-code-security` (pre-PR run)

Deterministic code-security mission: `kp-inventory` → tool plan → `kpadapter` scanners →
`receipt.json` plus `report.md` and `report.sarif` under `--out`. Each run also writes
`modules/<module>.json` — one valid run receipt per specialized module (schema **1.5**, with a
derived `run_id` and the same `base_sha` / `head_sha` as the aggregate). The top-level
`receipt.json` remains the full-run aggregate (schema **1.4** when module metadata is present);
use it for gate/verdict and the module files for per-module audit. Policy defaults to **advisory**
(`.kp/code-security/policy.json`); gate mode blocks only when configured.

```bash
kp-code-security run --root /path/to/repo --out ./kp-out
kp-code-security run --root /path/to/repo --out ./kp-out --base origin/main
kp-code-security run --root /path/to/repo --out ./kp-out --validate-candidates
kp-code-security run --root /path/to/repo --out ./kp-out --budget-seconds 600 --max-parallel 4
kp-code-security report --receipt ./kp-out/receipt.json
```

`--budget-seconds N` caps wall-clock time for adapter execution (`0` = no deadline, the default).
When the budget elapses before a tool runs, that tool is recorded as `coverage: not_run` with
`coverage_reason: budget exhausted`; the run is **incomplete** (exit **4**) like other coverage
gaps — not a clean advisory pass. Tools already running may finish or be cancelled depending on
parallelism and adapter behavior.

`--max-parallel N` limits how many adapters may run at once (`0` or `1` = sequential, the default).
Higher values can shorten wall time on capable machines; they do not bypass the budget.

**File scan scope (default):** adapters and `kp-inventory` scan only paths that are tracked or
untracked-but-not-ignored (`git ls-files -co --exclude-standard`) when `--root` is a git
repository root. Ignored trees such as `.venv/` and operator-private dirs are excluded so tools
like `bandit` do not time out and findings do not cite gitignored paths. Outside a git repo,
the walk skips common environment directories (`.venv`, `venv`, `node_modules`, `.git`, `vendor`).
The rule and file count appear in `report.md` and on the stderr summary line after `run`.
Use `--include-ignored` to opt in to scanning gitignored paths (never the default).

A single scanner failure or a finding with an invalid `location.path` does **not** abort the whole
run. Failed tools are recorded in `tools[]` with `coverage: failed`, a bounded `coverage_reason`,
and a best-effort `version` (or `unknown`). Findings whose paths cannot be normalized to a
repo-relative path under `--root` are dropped and the emitting tool is marked failed with a
`coverage_reason` such as `N finding(s) dropped: invalid location path`. The run still writes
`receipt.json` and exits **4** when coverage is incomplete because a tool failed, is missing, is not
authorized, or did not run (same as budget exhaustion).

Semgrep with no operator rules bundle is `coverage: not_configured`, not `failed`. The run still
writes the receipt and exits **5**. Stderr and `report.md` name the way to finish: `kp-code-security
--offline-bundle` (operator bundle; `MANIFEST.sha256` is verified). Rules that ship in the target
repository are not an equivalent path. Trust them only when you trust that repository. A hostile
repository can ship empty rules and look complete. `kp-health` checks the host substrate; it does
not supply this bundle. Exit **4** is a tool failure. Exit **5** is only this configuration gap.

A repository that contains a Dockerfile or other infrastructure-as-code keeps `hadolint`, `kics`,
and `trivy` applicable. `kp-code-security` looks each one up on `PATH`. A missing binary stays
`coverage: not_installed`, `Verdict()` stays `incomplete`, and the run exits **4**. That gap is
real coverage, not an optional skip. [SETUP.md](../SETUP.md) records how to put the three binaries
on `PATH` for a run that can complete those tools.

`--dev-trust-working-tree-manifest` (local development only) reads `.kp-synthetic-data` from the checkout when `--base` is omitted; the default is fail-closed (manifest ignored).

#### Offline bundle (air-gapped operation, opt-in)

Without `--offline-bundle`, behavior matches a normal networked run. When you pass a prepared bundle directory, `kp-code-security` loads and verifies it **before** any adapter runs: `metadata.json` (strict JSON), every listed file path stays inside the bundle (no traversal or symlink escape), and each entry’s `sha256` must match. A bad bundle is a usage/integrity error (non-zero exit, no partial scan, no `receipt.json`).

```bash
kp-code-security run --root /path/to/repo --out ./kp-out --offline-bundle /path/to/bundle
```

The bundle supplies pinned Semgrep rules. At scan time the adapter checks `rules/MANIFEST.sha256` the same way it checks a rules tree that ships with KP. That check is not the `rules/` directory of the repository being scanned. The bundle also supplies a local OSV vulnerability snapshot for `osv-scanner` offline mode. The run receipt may include `snapshot_ages[]` (schema **1.4**): each row names the snapshot, its kind (`rules` or `vulndb`), `captured_at` (RFC3339 UTC), and `age_seconds` at run finish. KP **reports** ages only; refresh cadence and maximum acceptable age are operator policy.

Missing, corrupt, or unusable offline vulnerability data must not look like a clean scan: expect `coverage: failed` or `not_installed` with an honest `coverage_reason` (for example when `osv-scanner` has no usable offline database under the bundled cache layout). Bundle `sha256` entries cover only the single file path listed per row (the vulndb snapshot is a directory-level cache of ecosystem zips, not one hashed blob); `metadata.json` is not signed. KP does **not** ship scanner binaries (`semgrep`, `osv-scanner`, etc.); stage them on the host like any other tool. `kp-install` and harness setup assume network access and are not aimed at air-gapped machines.

##### Operator rule pack and license

Keen Platypus is BSD-3. Rules in the public Semgrep registry are under the
[Semgrep Rules License v1.0](https://github.com/semgrep/semgrep-rules/blob/develop/LICENSE),
which is not an open-source license. KP does not vendor or package those rules, and they do not
belong in this git tree. The operator builds the bundle from rules they have the right to use:
rules they write, the YAML files KP authors under `rules/semgrep/` (BSD-3, not copied from the
registry), or registry rules they download and use under that license, outside this repository.

A `rules/` directory inside the repository being scanned is not this bundle. The exit 5 paragraph
under `kp-code-security` (pre-PR run) states the same rule: trust target-repo rules only when you
trust that repository. A hostile repository can ship empty rules and look complete.

##### Build `rules/` and `MANIFEST.sha256`

`go/kpoffline/testdata/bundle/v1` is the shape `kpoffline.Load` accepts. A rules-only bundle needs
three pieces:

1. Regular files under `rules/semgrep/`. The loader rejects a symlink.
2. `rules/MANIFEST.sha256`, in `sha256sum` form: 64 lowercase hex digits, two spaces, then a path
   relative to the `rules/` directory (`semgrep/example.yaml`). Blank lines and `#` comments are
   ignored. Every regular file under `rules/semgrep/` must appear. A missing line, a hash mismatch,
   `..`, or an absolute path fails closed. The manifest does not list itself.
3. `metadata.json` at the bundle root. Strict JSON, no unknown fields. `bundle_version` is
   non-empty. `created_at` and `captured_at` are RFC3339 timestamps with a `Z` suffix. The single
   `rules` entry points at `rules/MANIFEST.sha256` and stores the SHA-256 of that manifest file.
   `Load` checks that digest and uses the manifest's directory as the rules root. A `vulndb` entry
   stays optional; the paragraph above covers it.

```bash
BUNDLE="${HOME}/kp-semgrep-bundle"
mkdir -p "$BUNDLE/rules/semgrep"
# Copy rules you may use into "$BUNDLE/rules/semgrep/".
# YAML under rules/semgrep/ in a keen-platypus checkout is BSD-3.
# Do not commit Semgrep registry rules into the keen-platypus tree.

(
  cd "$BUNDLE/rules"
  find semgrep -type f -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' rel; do
    sha256sum "$rel"
  done > MANIFEST.sha256
)

manifest_sha=$(sha256sum "$BUNDLE/rules/MANIFEST.sha256" | awk '{print $1}')
stamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cat > "$BUNDLE/metadata.json" <<EOF
{
  "bundle_version": "1",
  "created_at": "${stamp}",
  "entries": [
    {
      "name": "operator-rules",
      "kind": "rules",
      "path": "rules/MANIFEST.sha256",
      "sha256": "${manifest_sha}",
      "captured_at": "${stamp}"
    }
  ]
}
EOF

kp-code-security run --root /path/to/repo --out ./kp-out --offline-bundle "$BUNDLE"
```

`sha256sum` prints the two spaces the checker requires. Keep rule paths free of newlines.

Exit codes: `0` advisory OK; `1` gate failure (findings over threshold); `2` usage; `3` invalid receipt; `4` incomplete run (tool failed, not installed, not authorized, or not run — never treated as clean); `5` incomplete only because a tool is `not_configured` (semgrep needs `--offline-bundle`)
(`report`). Requires a git checkout at `--root` for snapshot SHAs (#233 base ref optional).
Known gaps for this release: [CODE_SECURITY_KNOWN_LIMITS.md](CODE_SECURITY_KNOWN_LIMITS.md).

#### Periodic scheduling (local timer, not enabled by default)

Whole-repository scans use `--surface periodic` (no `--base`). Keep history outside the
repository with `--history-dir` (per repo, for example under `$XDG_STATE_HOME/kp-code-security/<instance>/history`).

**Cross-run proposal dedup:** when `--history-dir` is set, `proposals.json` lists only
fingerprints never proposed in earlier runs for that history directory (`cross_run_dedup`:
`history`). Findings that were already proposed appear under `already_proposed` with the
`first_proposed_run_id` from the history index (nothing is hidden). Findings that enter the
baseline or an active suppression are not proposed (existing classify rules). Without
`--history-dir`, each periodic run has no memory across runs (`cross_run_dedup`: `none`) and
may repeat the same proposals.

Template units live in `templates/systemd/` (`kp-code-security-periodic@.service` and
`.timer`). They are **user** units: the instance name is the **escaped repository path**
(`systemd-escape --path`), and each instance gets its own state under
`$XDG_STATE_HOME/kp-code-security/<instance>/` (run output and history do not mix repos).

```bash
escaped="$(systemd-escape --path "/path/to/repo")"
mkdir -p ~/.config/systemd/user
cp templates/systemd/kp-code-security-periodic@.service ~/.config/systemd/user/
cp templates/systemd/kp-code-security-periodic@.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now "kp-code-security-periodic@${escaped}.timer"
systemctl --user list-timers 'kp-code-security-periodic@*'
```

The template `ExecStart` uses `%h/.local/bin/kp-code-security` (same layout as `kp-install`).
Air-gapped hosts must stage that binary themselves; `kp-install` / harness setup assume network.

Equivalent **cron** (no systemd; still no shell wrapper around KP):

```bash
0 3 * * * "$HOME/.local/bin/kp-code-security" run --surface periodic --root /path/to/repo --out "$XDG_STATE_HOME/kp-code-security/$(systemd-escape --path /path/to/repo)/run" --history-dir "$XDG_STATE_HOME/kp-code-security/$(systemd-escape --path /path/to/repo)/history"
```

Opt-in notifications (`--notify webhook` or `--notify signal`) call `kp-notify-webhook` / `kp-notify-signal`
directly (no shell). The message includes verdict, counts, and the relative `proposals.json` path only.
Delivery outcome is recorded in `<out>/delivery.json` (`not_attempted` when notify credentials are
absent). Notify failures do not change the scan exit code.

---

## 2. TUI (Stages 1–4.5 + optional Stage 5)

```bash
# pipx (or any console script on PATH)
kp-tui

# checkout — build first, then run the Go binary (not under bin/)
./scripts/build-operator-native.sh
./tui/kp-tui
```

KP is a **recon CLI with a Bubble Tea TUI**, not a service. There is no default HTTP port.

1. **Mission picker** — security-recon vs code-review (`h`/`l` or arrows, Enter).
1. **Target** (recon) — one host; Enter starts Stage 1 (`kp-recon`).
1. **Phases** — `←` / `→` (or `h` / `l`). Moving right into Stage 2 runs `kp-vuln-scan`; into

   Stage 3 runs `kp-cve-lookup --batch`; into publish runs `kp-publish` when inputs are ready.

1. **Findings** — `↑` / `↓` (or `k` / `down`). **`j` judges the selected finding** via

   `kp-validate-phased <target> --finding <line> --answer-only` (harness/ACP — the TUI has no
   direct model client). Empty answer only; does not re-judge.

1. **Stage 4.5** — Validation Agent (Layer C + Layer A) is in the phase strip; CLI equivalents

   below. Do not skip Layer C.

1. **Legacy panel** — **`S`** still confirms `kp-deep-test` (local `strix` required). Arrow keys

   never start it. Documented Stage 5 is `kp-striker` in §3.

1. **`q` / Esc / Ctrl+C** — quit (during a phased review run, this also stops the child
   `kp-review-phased` process group).

The TUI calls the **same wrappers** as the CLI and has **no model client**. Recon panels still
clip long output at the head (`truncateForPanel`). **Phased PR / `--base` reviews** use
`kp-review-phased --json-out` (machine-readable report; see `docs/PHASED_REVIEW_REPORT_SCHEMA.md`)
instead of parsing stdout. While the run is active, the panel shows a **stage strip** (1 / 1.5 / 2 /
3 / 4), the current file or claim, **condensed harness lines** (not raw ACP ids), deduped transport
notes, elapsed time, and the **log path from the start**; `↑`/`↓` scroll that panel. The log file is
created exclusively at run start and appended live under
`${XDG_STATE_HOME:-$HOME/.local/state}/kp/tui-runs/<mission>-<UTC>.log` (mode `0600`, directory
`0700`) so you can `less -R` it in another terminal.

After the run, the **result view** shows a text badge (`ACHADOS n`, `LIMPO`, `SEM VEREDITO`, `ERRO`),
counters, and a findings list (`↑`/`↓`, severity chips, `no diff` / `fora do diff` tags). **Enter**
opens detail; **`l`** opens the raw log in a scrollable pane; **`r`** toggles refuted rows (collapsed by
default). **Posting is opt-in:** **`c`** previews an inline comment for the selected **confirmed**
in-diff finding via `kp-code-review-pr-comment --from-report … --finding … --dry-run`; **`P`**
confirms the same post (repo/PR always come from the report). **`S`** previews a single issue
summary; **`P`** posts it. Out-of-diff confirmed rows cannot use **`c`** (use **`S`**). The TUI never
calls `gh` directly.

**Code-review mission** — three entries:

1. **Local path** — `kp-code-review` then tier-0; **`j`** does not call `kp-review`; it shows a
   one-line pointer to phased entries.
2. **Strong PR review** — owner/repo + PR number (placeholders are hints only; empty fields show an
   on-screen error). Runs `kp-review-phased --provider ladder` with optional
   `--allow-external-tier` only when **Ctrl+E** toggled on (default off; status shown as
   `tier externo: NÃO/SIM`). Ladder display uses `KP_REVIEW_LADDER_PROFILES` or “active harness
   profile” when unset.
3. **Pre-PR review (`--base REF`)** — typed git ref in the current worktree; same ladder toggle,
   streaming, tail, and log as strong PR.

**Scenario — open the TUI from a clone after building natives:**

```bash
./scripts/build-operator-native.sh
./tui/kp-tui
# Pick security-recon → enter one host → wait for Stage 1 panel output (truncated if long).
```

---

## 3. CLI pipeline (authorized single host)

Every recon-stage wrapper takes **one** target (or flags that still bind to one host). CIDR,
lists, and wildcards are rejected (`REJEITADO` on `kp-recon`). Never call `nmap` / `nikto`
directly for a KP mission.

### Stage 0 — pre-scan gate

```bash
kp-health --target 127.0.0.1 --port 443 --https
```

Exit 0: target answers. Non-zero: stop. `kp-health` **without** `--target` probes **your
machine** (toolchain), not the scan target. `--json` adds an `inference` object:
`backend`, `endpoint`, `reachable`, `model`, `num_ctx_loaded`, `slots_total`,
`slots_busy`, `queue_depth`, `notes`. `reachable` may be JSON `null` when the
configured endpoint is not on loopback/private space (no probe; see #261). Slots
stay null when the backend does not expose them.

Auto-detection (`KP_INFERENCE_BACKEND=auto`, default) tries Ollama `GET /api/ps`
on a **local** base from `KP_OLLAMA_URL` / `OLLAMA_URL` (default
`<http://127.0.0.1:1143>4`), then OpenAI-compatible `GET /v1/models` on
`KP_OPENAI_BASE_URL` or the same stripped base. Override with
`KP_INFERENCE_BACKEND=ollama|openai-compat|llama-server`. Bases may include the
full chat URL; kp-health strips `/v1/chat/completions` or `/v1` before probing
(no prompt is sent). Non-local URLs are never fetched.

`ollama list` still reports the Ollama CLI daemon. When `inference.reachable` is
true via another backend (`openai-compat`, `llama-server`), a failed `ollama list`
is **info**, not **fail**. When no inference backend is reachable, `ollama list`
failure stays **fail** and exit code is non-zero.

`KP_INFERENCE_FIXTURE` is a test file, not the production path.

On a checkout, substrate mode also reads `bin/.kp-build-stamp` when present. **Stamp v2**
checks each listed binary: stale when the file is missing, its sha256 differs from the stamp,
or `git diff` from the stamp commit to `HEAD` touches that binary’s `sources` (docs-only
commits do not mark natives stale). You get one **`[warn] native-build-stamp`** line per stale
binary (`carimbo=` / `HEAD=` short hashes plus up to three changed paths), or an **`[info]`**
summary when all are aligned. **Stamp v1** (no `binaries` array) keeps the older coarse rule:
any `commit` ≠ `HEAD` warning. None of this changes the exit code. A missing stamp file yields
**`[info]`** suggesting `scripts/build-native-bins.sh` — not a warning.

Substrate mode also reports the configured **harness** (`KP_HARNESS_CMD`, default `zero` on
`PATH`): absolute path plus the first line of `--version`. The same resolution writes a
`kp-harness:` receipt (path, version, sha256) and, when `kp-otel` wraps the process, those
three fields on the span. `KP_HARNESS_SHA256`, when set, must match the resolved file; unset
means no pin. It then runs `<harness> providers list --json` (read-only; no
`providers use` / `add` / `setup`). Each provider becomes a check line with kind, model,
**host only** (from `baseUrl`, never path/query), active flag, and whether a key is configured
(`sim` / `não` — booleans only, never key material). A local host whose model tag is in
`ollama list` is **`ok`**. The same tag missing from that list is **`fail`** when the provider
is active and **`warn`** (pointing at `kp-doctor`) when it is not. When `ollama list` itself
fails, that local tag is **`warn`** (`ollama list indisponível; tag não confirmada`) and the
process exit stays the same, because only a **`fail`** line changes it. A model with `/`, or
with no model, is not an Ollama tag and stays **`ok`**. External hosts stay **`info`**. When the **active** provider points at an external
host, **`[warn]
harness-provider-active`** reminds you that bare harness calls without an explicit profile leave
this machine; KP tools pick profiles per call (`--profile` / `ZERO_PROVIDER`), other tools do
not. A failed or unparseable providers list is **`[info]`** only and does not fail the run.

```bash
kp-health --json
kp-health --install-missing          # TTY: [s/N]; CI needs --yes or KP_INSTALL_CONFIRM=1
kp-health --install-missing --dry-run
kp-health --mark-scan-ok
kp-status --json                     # photo of this machine; exit 0 when it prints
kp-doctor --json                     # declared control vs what this host enforces; exit 1 on contradiction
```

`kp-status` does not probe a scan target and does not install. `kp-doctor` owns the skill-hash check, PATH shadow, loopback profile tags missing from `ollama list` (one line per tag), and the Pipelock client line. Every harness probe uses `KP_HARNESS_CMD` (default `zero`). The version rule exists only for known harnesses: `zero` needs `X.Y.Z >= 0.13.0` (header timeout and ACP usage, Twigpine/zero#1106 and #1137, tag `v0.10.0`), or the legacy `hdrtimeout`/`acpusage` build suffix. Any other harness is **`info`** with its `--version` line: usage and header timeout are confirmed only by the report (`tokens=n/d` means no usage). Model-free capability probes: `<harness> acp --help` must exit 0 with the subcommand's own help, and so must `<harness> <sub> --help` when `KP_HARNESS_EXEC_SUBCOMMAND` is set; exit 0 with the root help is **`info`**. For `zero` it also runs `zero exec --plan --list-tools` (no model) and fails when the tool `skill` is not visible (keen-platypus#393); `kp-health` runs the same probe, also only for `zero`; for any other harness `harness-tools` is **`info`** (keen-platypus#467, #469). With another harness the `skills.lock` check is **`info`**: that lock is the zero's. The phased ladder stays on ACP; that probe does not switch the transport. A checkout binary that loses `PATH` to another file is a **`warn`** on `kp-health` with both paths. Pipelock absent is info unless `KP_PIPELOCK_REQUIRED=1`. A clean doctor run is not permission to execute a skill.

`grype` is filesystem SCA of the target and `--install-missing` offers it when the binary is absent. `oscap` and `lynis` audit the host that runs KP, not the repository. They stay off unless `KP_HOST_POSTURE=1`, which also turns on their install lines. Without that variable, health and doctor print one info line that names the switch. SCAP content is `KP_OSCAP_CONTENT` or `/usr/share/xml/scap/ssg/content`. A declared profile or content path that is incomplete fails `kp-doctor` only while posture is on. Package names: brew `grype` / `lynis` / `openscap`; apt and dnf `lynis` and `openscap-scanner`; apt SCAP content `ssg-base` (Debian derivative: `ssg-debderived`); dnf `scap-security-guide`. apt has no `grype` package. KP does not run a downloaded install script.

**Scenario — substrate OK, then pre-scan a lab host before nmap:**

```bash
kp-health --json | jq '.inference.reachable'    # your machine / inference backend
kp-health --target 192.168.1.10 --port 443 --https
echo $?   # 0 → proceed to kp-recon; non-zero → stop (see TROUBLESHOOTING.md)
```

### Stage 1 — recon (Go, via Python shim)

```bash
kp-recon 127.0.0.1 | tee recon.txt
```

`kp-recon` writes nmap only on stdout. It does not create the file `--nmap-output` expects.
Save that stdout (`tee` or a redirect) and pass the same file to Stage 2 and the template scan.
A pipe also feeds the parser, because those tools read stdin when it is a pipe:

```bash
kp-recon 127.0.0.1 | tee recon.txt
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt
kp-template-scan 127.0.0.1 --nmap-output recon.txt
# equivalent for vuln-scan when you do not need the file:
kp-recon 127.0.0.1 | kp-vuln-scan 127.0.0.1
```

Without a readable Stage 1 transcript, stderr says so and the scan uses the ten default web ports.

A rootless podman container IP is not routed from the host network namespace. The same single-target command reaches that IP only inside `podman unshare --rootless-netns`. The single-target check still rejects CIDR, lists, and wildcards.

Runs public **RDAP** first (IANA bootstrap + HTTPS JSON; skipped for loopback/RFC1918),
then `nmap -sV --open --script "default and safe"` under `timeout`, then `kp-redact`
(fail-closed). Env: `KP_RECON_NMAP_TIMEOUT` (seconds, default **60**);
`KP_RECON_RDAP_TIMEOUT` (default **15**); `KP_RECON_RDAP=0` disables RDAP.
Deprecated alias: `KP_ZERO_RECON_NMAP_TIMEOUT`. FPC tools that spawn `kp-recon` internally
(`kp-validate`, `kp-validate-phased` without `--finding`) honor **`KP_RECON_BIN`**: absolute
path to the `kp-recon` binary; unset uses the repo native under `go/kp-recon/` (not a same-named
shim on `PATH`). FPC review tools that spawn **`kp-code-review`** in Stage 1 (`kp-review`,
`kp-review-phased`, `kp-issue-triage`) honor **`KP_CODE_REVIEW_BIN`** with the same absolute-path
rules; unset uses `fpc/kp-code-review/kp_code_review`. A timeout prints `[!] nmap: timeout …`
and does **not** by itself mean the wrapper crashed. RDAP HTTP errors print `[!] rdap:`
and do **not** abort nmap.

Recorded lab run (2026-09-10, `QUICKSTART.md`): localhost needed
`KP_RECON_NMAP_TIMEOUT=280`; inventory included OpenSSH **9.6p1** on 22 and nginx **1.31.4** on 80
among other open ports.

### Stage 2 — vuln-scan (Go, via Python shim)

```bash
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt | tee vuln.txt
```

`recon.txt` is the stdout of `kp-recon` (see Stage 1). whatweb (if installed), `curl -I`, nikto on ports parsed from that transcript (or the ten default web ports when the transcript is missing). Timeouts: `KP_VULN_SCAN_{WHATWEB,CURL,NIKTO,PANEL,TLS}_TIMEOUT` (defaults 20 / 8 / 120 for
the first three). Secret redaction is built in via `kp-redact`.

Opt-in TLS wire verify (**never default**):

```bash
kp-vuln-scan 127.0.0.1 --tshark-tls-verify --nmap-output recon.txt
# or: KP_VULN_SCAN_TSHARK=1 kp-vuln-scan 127.0.0.1
```

Needs `CAP_NET_RAW` / wireshark group; missing capture privilege **skips** that check, does not
abort the whole stage.

### Stage 2 Nível 2 — passive tshark (`kp-passive-recon`, FPC)

Direct `tshark` wrapper. **Never** via `zero`. Interface is argv (not interpolated in a shell):

```bash
kp-passive-recon lo 3
# iface required; optional packet count → tshark -c
```

Output is `tshark -T fields` (`frame.number`, `frame.protocols`, `ip.src`, `ip.dst`) — not
`-T json`. Zero packets is a hard fail. Host privilege: [TROUBLESHOOTING.md](TROUBLESHOOTING.md)
(*kp-passive-recon*). Env: `KP_TSHARK_BIN`, `KP_PASSIVE_RECON_TIMEOUT_MS`.

### Stage 2b — single credential check (Go, opt-in only)

```bash
bin/kp-cred-check --target 127.0.0.1 --path /login \
  --user USER --password PASS --confirmo-teste-unico [--allow-http]
```

One POST, no wordlist. Confirm with `--confirmo-teste-unico` or `KP_CRED_CHECK_CONFIRM=1`.
Default scheme HTTPS. Exit **4** = lockout/rate-limit — do not auto-retry.

### Stage 2c — template scan (Go, sibling wrapper; not Nuclei-named)

Deterministic YAML templates against **one** host. Wrapper always passes `-no-interactsh` and
`-disable-update-check`. Templates come from a **local pinned directory**
(`templates/kp-template-scan/` or `--templates` / `KP_TEMPLATE_SCAN_TEMPLATES`) — empty catalog
fails closed (no GitHub download). Each YAML file is parsed and rejected unless its **root keys**
are in the structural allowlist (`id`, `info`, `http`, `dns`, `ssl`, `tcp`, `variables`,
`requests`) and it contains no executable constructs (`code`, `javascript`, `headless`, `exec`,
…); see [ASSURANCE_CASE.md](ASSURANCE_CASE.md) (*pickle vs safetensors*). Nuclei binary checksum:
`go/kp-template-scan/nuclei.lock.json`.
Optional wire check: `KP_TEMPLATE_SCAN_TSHARK_EXFIL=1` captures DNS (`udp/tcp 53`) during the
scan (iface `KP_TEMPLATE_SCAN_TSHARK_IFACE`, default try `any` then `lo`; duration
`KP_TEMPLATE_SCAN_TSHARK_DURATION_SEC`, default 20; bats use 1). Stderr summary:
`DNS queries: N`, plus `EXFIL:` if a name matches Interactsh/OAST **or** update-check needles
(`github.com`, `projectdiscovery.io`). A capture that fails to start stays silent. A tshark that exits after start prints `captura NAO ativa` on stderr, and the scan withholds the `nenhum domínio bateu` line.
Nuclei **sha256 pin** for each GOOS: `go/kp-template-scan/nuclei.lock.json` (release **v3.11.1**, operator-measured binary hashes). A missing or mismatched pin fails closed. `KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1` skips the pin and prints a stderr warning on every use.
The pin is the sha256 of the official release binary. A local build (`go install`) never matches it.

To provide that binary without replacing the `nuclei` already on `PATH`:

```bash
mkdir -p "$HOME/.local/opt/nuclei-v3.11.1"
cd "$HOME/.local/opt/nuclei-v3.11.1"
gh release download v3.11.1 -R projectdiscovery/nuclei \
  -p 'nuclei_3.11.1_linux_amd64.zip' -p 'nuclei_3.11.1_checksums.txt'
sha256sum -c --ignore-missing nuclei_3.11.1_checksums.txt
unzip -o nuclei_3.11.1_linux_amd64.zip nuclei
sha256sum nuclei
# compare that digest with linux/amd64 in go/kp-template-scan/nuclei.lock.json
export KP_TEMPLATE_SCAN_NUCLEI_BIN="$HOME/.local/opt/nuclei-v3.11.1/nuclei"
```

Pick the asset for the host GOOS/GOARCH. Leave the `nuclei` on `PATH` untouched.

On 2026-10-06, in a temporary directory, `sha256sum -c --ignore-missing nuclei_3.11.1_checksums.txt` reported `nuclei_3.11.1_linux_amd64.zip: OK`, and the extracted `nuclei` matched the `linux/amd64` pin in the lock. With `KP_TEMPLATE_SCAN_SKIP_BIN_PIN` unset and `KP_TEMPLATE_SCAN_NUCLEI_BIN` pointing at that binary:

```bash
kp-template-scan 127.0.0.1 --nmap-output ports.txt
```

`ports.txt` named only `8765/tcp open`, a Python HTTP server bound to `127.0.0.1`. Exit 0. Stdout reported one loaded template, one target, and a match of `kp-pinned-catalog-placeholder` on `http://127.0.0.1:8765/`. The `nuclei` already on `PATH` stayed in place.

```bash
kp-template-scan 127.0.0.1 --nmap-output recon.txt
# intrusive/default-login/fuzz/dos tags: named opt-in + second confirm
kp-template-scan 127.0.0.1 --allow-intrusive-tags --confirmo-tags-intrusivas
# optional: KP_TEMPLATE_SCAN_TSHARK_EXFIL=1 kp-template-scan 127.0.0.1 --nmap-output recon.txt
```

### Stage 3 — CVE lookup (Go, `go/kp-cve-lookup/`)

NVD REST API 2.0 via `net/http` + typed JSON (no `curl`/`jq` on the execution path). **NVD**
matches version ranges via CPE. The tool does not guess semver.

```bash
kp-cve-lookup --product OpenSSH --version 9.6p1
kp-cve-lookup --product nginx --version 1.31.4
printf 'OpenSSH|9.6p1\nnginx|1.31.4\n' | kp-cve-lookup --batch
kp-cve-lookup --cpe23 'cpe:2.3:a:openbsd:openssh:9.6:p1:*:*:*:*:*:*'
kp-cve-lookup --keyword "obscure product"   # fallback: not version-filtered
```

`--json` on a single query returns the NVD JSON plus a `kev` array when the HTTP status is 200.
`--batch --json` returns one envelope: `lookup_status` is `ok`, `partial`, or `failed`, and each
row repeats that status. `vulnerabilities` is present only on `ok` rows (an empty array there is
a real zero). A failed row omits the array. `--limit N` (env `ZERO_CVE_LIMIT`, default 20).

Each successful CVE carries a `kev` object (`in_kev`, `date_added`, `due_date`, `ransomware`,
`source`, `snapshot_version`, `snapshot_age_days`). Text mode prints a `KEV:` line.
`kp-cve-lookup` reads `cisaExploitAdd` and `cisaActionDue` from that same NVD CVE 2.0 record
(`source` `nvd`). It does not call CISA. When those fields are empty, it reads the pinned catalog
`data/kev/known_exploited_vulnerabilities.json` (`catalogVersion` **2026.10.02**, released
**2026-10-02**, 1733 entries, sha256 in `data/kev/PIN`) if that file is visible from the working
directory or the binary. `KP_KEV_SNAPSHOT` points at another file and skips the bundled sha256
check. The tool never downloads the catalog.

`in_kev` is `true`, `false`, or `"unknown"`. `false` means that verified snapshot omits the CVE.
A missing file, a hash mismatch, or broken JSON yields `"unknown"`, never `false`. A CVE outside
the KEV catalog is not proof that nobody is exploiting it. `due_date` is the CISA action date in
the catalog, not a deadline for every operator. `ransomware` comes from the snapshot.

Optional `NVD_API_KEY` header (`apiKey`). Unset, the public limit is 5 requests / 30s and stderr
warns before the first query; a batch of several products can receive HTTP 429. With a key the
limit is 50 requests / 30s. **Never** commit the key. A missing key does not by itself change the
exit status.

Exit **0** when every query returns HTTP 200. Exit **1** on usage errors. Exit **3** when any
query fails after retries (`lookup_status` `failed` or `partial` on stderr, and in the JSON
envelope when `--json` is set). Text mode does not print “nenhum CVE encontrado” for that failure.

Recorded lab run: OpenSSH 9.6p1 returned CVEs including **CVE-2024-6387** (RegreSSHion);
nginx 1.31.4 returned **zero** with `lookup_status` `ok` — absence is the finding.

### Stage 4 — correlation (`kp-stage4`)

```bash
kp-stage4 --cve cve.txt --evidence path/to/cve.txt [--recon recon.txt] [--vuln vuln.txt]
```

The binary joins CVE ids that already appear in `--cve`. Each hit is one
`kp-finding.v1` object, `candidate_state` `inconclusive`, validated against
`schemas/kp-finding.v1.schema.json` before it is printed. An id that also
appears in `--recon` or `--vuln` is `stage4.cve-in-scan`. An id only in the
lookup is `stage4.cve-lookup-only`. Zero ids is `stage4.no-cve`: absence is
the finding. The binary does not invent a CVE id and does not judge
exploitability or mitigation.

`--evidence` is the schema `location.path` (repo-relative, no `..`).
`--snapshot-sha` defaults to the SHA-256 of the `--cve` file.

LLM / operator judgment over that finding stays in
`skills/security-recon/SKILL.md`. TUI: **`j`**. Do not invent CVEs or mitigations.

Handoff to `kp-striker` is opt-in. When a finding is `stage4.cve-in-scan`, stderr
names the handoff and stops. The gate needs all three conditions:

1. the `--confirm-escalate` flag (the operator confirmation);
2. a grounded finding: a CVE id present in the lookup **and** in the `--recon` or `--vuln` text;
3. one `--target HOST`: not empty, no spaces, no leading `-`.

With the flag and any other condition missing, `kp-stage4` exits 2 and does not start
`kp-striker`. With all three, the binary writes the lookup, the scan text, and the findings, then
execs `kp-striker HOST --dast FILE` (`KP_STRIKER_BIN` overrides the binary; absolute and executable, see §8).
The ammo file is removed after that handoff, whether the striker exits 0 or fails to start.
Stage 5 does not run by default.

> ⚠️ **`kp-striker` called directly has no gate.** The three conditions above exist only on the
> `kp-stage4 --confirm-escalate` path. Use it directly only on an authorized target.

### Stage 4.5 — Validation Agent (mandatory before opt-in Stage 5)

Layer C (Go, RE2, **zero LLM**, **never a verdict**):

```bash
kp-layer-c --target 127.0.0.1 [--fingerprint vuln.txt] stage4.json
```

Reads a `security-finding` envelope (file or stdin). JSON out: `pass` or `flag` with
`MISSING_VERBATIM` / `TECH_MISMATCH` / `SCOPE_INVARIANT`. Exit 2 usage, 3 bad JSON.

Layer A (FPC, harness only — **not** a direct Ollama HTTP bypass):

```bash
kp-layer-a --from-layer-c layer-c.json [--target HOST] [--model NAME] [--dry-run]
```

Before the harness, Layer A reads the same inference probe as `kp-health --json`.
`reachable: false` exits **5** and does not call the harness. When both
`slots_busy` and `slots_total` are numbers and busy is at least total, exit **5**.
`num_ctx_loaded: null` is a stderr warning; the harness still runs.
In the TUI, Stage 4 `j` prints `reachable`, `slots_busy`/`slots_total`, and
`num_ctx_loaded` in the footer. That key does not start or stop a model session.

Orchestrator:

```bash
kp-stage45 --findings stage4.json --target HOST [--fingerprint FILE] [--model NAME]
kp-stage45 --findings stage4.json --target HOST --layer-c-only
```

Harness argv is assembled only in `fpc/common/kpharnessinvoke.pas`:
`KP_HARNESS_CMD` (default `zero`) and `KP_HARNESS_EXEC_SUBCOMMAND` (default `exec`).
`KP_LAYER_A_HARNESS_EXTRA_ARGS` (optional, space-separated) is appended opaquely to Layer A
`Extra` after `-f` / `-m` — Layer A does not validate those tokens. Empty harness output
fails a shape check (exit 4) — that is **not** a vulnerability verdict.

Do **not** use `bin/kp-validate-phased` as Stage 4.5: it is a per-port assessment through the harness (a spike of the phased design), not the Layer A judgment contract.

### Stage 5 — native pentest (`kp-striker`, phase 1, keen-platypus#326)

`kp-striker` is the documented Stage 5. Phase 1 runs recon and correlation on one authorized
target: deterministic `kp-*` tools first, then one ACP session. It does not call Strix, Docker,
or Caido. Phase 1 is not a finished pentest. Live attack confirmation, CLJ passage between
stages, and a comparison of two model families stay open.

> ⚠️ **The command below has no gate:** no confirmation flag, no grounded finding required. The
> gate is on the `kp-stage4 --confirm-escalate` path (Stage 4). Authorized targets only.

Run it after Stage 1–3 and `kp-code-review`, and pass their output as ammunition:

```bash
kp-striker TARGET --sast code-review-findings.txt --dast recon-vuln-scan-output.txt \
  --header "X-API-Key: ..." --max-turns 15
```

`man kp-striker` (`docs/man/kp-striker.1`, HONESTY OF STATE) records the limit: a live run
fabricated a scan when tools failed. `groundedInTarget()` rejects a harness answer that never
names the target. That check does not prove the finding.

Legacy, opt-in, not recommended: `kp-deep-test` still wraps a local `strix` binary. It is not
the Stage 5 path. Retire it later.

### Publish

Canonical path:

```bash
bin/kp-publish --findings envelope.json --name lab-127 --audience all --format all
```

`--audience dev|pmo|ciso|all`, `--format md|pdf|docx|jsonl|all`. `--comment-to pr|issue:OWNER/REPO#NUM`
posts a **summary** via `gh` only when that flag is set. `--dry-run` requires `--comment-to`.
Exit 3 = envelope contract failure (nothing rendered). Needs `pandoc` for several formats.

Legacy single-MD export (**bash**):

```bash
bin/kp-recon-export --target labhost --file report.md
bin/kp-recon-export-audience --target labhost --file report.md --format all
```

Output directory defaults to a local vault path unless `ZERO_RECON_OUT_DIR` /
`KP_RECON_AUDIENCE_OUT_DIR` is set. Prefer `kp-publish` unless you explicitly want the legacy
path. PDF via `md2pdf-igeti` on the legacy path may be missing.

---

## 4. Other Python-dispatched natives

```bash
printf 'Authorization: Bearer secret\n' | kp-redact
# → Authorization: [REDACTED:auth]
```

`kp-redact` is the fail-closed stdin→stdout filter used by recon/vuln-scan (Go, `go/kp-redact/`).

```bash
kp-harness-setup                 # install/refresh harness skill copies from this clone
kp-harness-setup --install-deps  # native package managers; TTY [s/N]; CI: --yes
kp-harness-setup --dry-run --json

zero-review                      # zero/tmux helper; skills not auto-installed (use kp-harness-setup or KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL=1 in-repo cwd)

KP_WEBHOOK_URLS='https://example.invalid/hook' kp-notify-webhook --stage 4 "correlation done"
# or KP_WEBHOOK_URLS_FILE; timeout KP_WEBHOOK_TIMEOUT (default 15s)

OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 kp-otel --stage 1 -- kp-recon 127.0.0.1
OTEL_EXPORTER_OTLP_CERTIFICATE=/path/to/ca.pem OTEL_EXPORTER_OTLP_ENDPOINT=https://collector.example kp-otel --stage 1 -- true
```

`OTEL_EXPORTER_OTLP_CERTIFICATE` (OpenTelemetry standard) adds a PEM CA to the OTLP HTTP client
(rustls webpki roots only by default; `SSL_CERT_FILE` is not read). Missing or invalid PEM logs a
warning naming the variable; the wrapped command still runs and keeps its exit code. Export failure
messages distinguish HTTP status from TLS/connection errors (no misleading `curl_ok` text).

Missing webhook or OTLP endpoint is a **loud** failure (exit 3), not a silent skip. `kp-otel` exit is always the wrapped command; export failure is stderr only. After any `skills/*/SKILL.md`
edit, run `kp-harness-setup` so the harness global store matches the clone (#101/#102).
`kp-harness-setup` uses `KP_HARNESS_CMD` (default `zero`). It installs skills with `zero skills add`,
and `--install-deps` installs only `zero`; with any other harness each skill is **`info`** (load
them through that harness) and a missing harness fails naming it. `kp-health --install-missing`
likewise installs only `zero` and names any other missing harness (keen-platypus#469).

### `zero` providers (not the KP review ladder)

`zero-review` no longer starts a session. It tells you to use `kp-review-phased` and exits 2 (keen-platypus#390).

`zero` supports more than one provider, one active at a time:

- **Cloud:** ChatGPT (and similar) via OAuth (`zero providers use chatgpt`).
- **Local:** several Ollama-blob profiles, including `granite-local` and `ik-llama-local` (ik_llama.cpp). When #217 (dev repo issues #217) was filed, the selected local profile on the operator workstation was `ik-llama-local`.

There is **no automatic fallback** from one `zero` provider to another. If the active local server is not listening, `zero` reports JSON-RPC **-32603** (`upstream unreachable` / `connection refused`). That is an expected lab condition, not a Keen Platypus defect (#217). Switch provider yourself (`zero providers use <name>`) or start the local server.

That is different from `kp-review-phased` with `--provider ladder` (default): it walks the ordered harness profiles of `KP_REVIEW_LADDER_PROFILES` (empty = the active profile), one harness call per question, and moves to the next profile when a call cannot answer (#212); an explicit `--provider <profile>` is a single tier. Local vs external comes from the profile's `baseUrl`; external egress requires **`--allow-external-tier`** on the CLI **or** `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1` (API key alone does not authorize). The harness is driven over ACP by default (`KP_HARNESS_TRANSPORT=acp`, helper `go/kp-acp/`, mode `plan` because `kp-review-phased` requests it); `KP_HARNESS_TRANSPORT=exec` selects `zero exec`. Override the ACP agent argv with `KP_HARNESS_ACP_CMD` (full argv) or `KP_ZERO_ACP_BIN` / `KP_HARNESS_CMD` plus `KP_HARNESS_ACP_SUBCOMMAND` (default `acp`). `kp-issue-triage` is the same binary (issue subject, matrix `templates/kp-review-phased/issue.json`) and follows the same rules; the issue text is untrusted data, fenced in the prompt, and what leaves for an external profile goes through `kp-redact` first (fail closed). Inputs are checked at the door: `--pr` and `--issue` must be positive integers and `--repo` must be `OWNER/REPO` (letters, digits, `.`, `_`, `-`; the value is concatenated into an API path). A failing `gh api .../pulls/N/files` query ends the run with exit 1 before any model call, and a PR that removes a file is grounded without it (#218, #221). Design: `docs/plans/PLAN_KP_PHASED_HARNESS_MATRIX.md` (maintainer plan index:
[README.md](README.md#plans-and-pmo-english-only)).

**Model and tokens of each call (keen-platypus#465):** the `--json-out` `calls[]` and the call log say which model answered, never the presumed one, as `modelo: X (fonte: sessão|proxy|alias)`. The first source is the harness session store: after each call KP reads only the `provider_usage` lines that call added (`resolvedModel` and tokens; the other lines carry the prompt and are never kept). Its path is the single point **`KP_HARNESS_SESSION_EVENTS`**, with `{session}` (default `${XDG_DATA_HOME:-$HOME/.local/share}/zero/sessions/{session}/events.jsonl`; `off` turns it off). When the session does not resolve the model, the second source is the FreeLLMAPI proxy log, read only and only safe columns, when the three points **`KP_PROXY_REQUESTS_DB`** (absolute path of the proxy database), **`KP_PROXY_BASE_URL`** (the proxy's `baseUrl`) and **`KP_PROXY_CLIENT_UA`** (user-agent prefix of the harness, e.g. `zero/`) are all set and the profile's `baseUrl` is the proxy's. The join is by user-agent and time window, with the tokens as tie-break; in doubt it is `ambiguous` and no model is written. Known limit: without tokens from another source, a concurrent call with the same user-agent inside the window is not detected, so run one review at a time against the proxy. The proxy database is read through `libsqlite3.so.0` loaded at run time; without it the join is `unavailable` and the review goes on. Otherwise only the alias (`alias não resolvido`). The model-family table (`templates/kp-review-phased/model-families.json`) comes from the installed KP, never from the reviewed checkout. It is a prerequisite of every run that may call a model (keen-platypus#475): when it is absent, unreadable or invalid (`schema` other than 1, empty `families`, a family without `id` or names, a repeated `id`, or an `egress` other than `external`), `kp-review-phased` (`--pr` and `--base`), `kp-issue-triage` and `kp-validate-phased` refuse before any call with exit 1, the reason and the path searched. The family `auto` (a router, exact name) is external whatever its host: it needs `--allow-external-tier` and a redacted prompt (ADR-0019). To point the second opinion at one profile, copy the matrix and set `"profile"` on the `second_opinion` row (with `require_different_family: true`), then pass the copy in `KP_REVIEW_MATRIX`; the family rule still applies. A claim confirmed by one row and refuted by the second opinion stays `refuted` (ADR-0015); both answers, each with its model and source, are in `claims[].opinions`, the markdown and the comment.

**Breaker, round budget and tier-1 probe (keen-platypus#498):** every failed call gets a class (`usage_limit`, `timeout`, `rate_limit`, `empty_answer`, `no_tools`, `harness_error`, `budget_exhausted`). `rate limit error: The usage limit has been reached` is permanent: the profile's breaker opens on the first one and the profile is skipped, without a call, for the rest of the run (`pulado (disjuntor aberto: <classe>)`). The other classes open it after **`KP_REVIEW_PHASED_BREAKER_N`** failures in a row of the same class (1..100, default 3); an answer resets the count. **`KP_REVIEW_PHASED_DEADLINE_S`** is the caller's deadline in seconds (1..604800, from the start of the run; unset = no budget) and **`KP_REVIEW_PHASED_BUDGET_PCT`** the share of it the LLM may use (1..100, default 80), counted from the end of the deterministic stage 1 and never past the deadline (keen-platypus#515). In `--pr`, stage 1 runs one `kp-code-review` per file, up to **`KP_REVIEW_PHASED_STAGE1_PARALLEL`** at a time (1..32, default `min(8, CPUs)`, `1` = serial), joined in file order; the deadline bounds it, and a stage 1 cut by it ends the run `partial` (exit 0) without stage 2. With stage 1 complete, a run whose LLM calls all failed is `partial` with exit 0, not `failed`. With a budget, each call gets at most what is left of it; under one second left no call is made, the question fails with `budget_exhausted`, and the run closes with its report and `- cobertura parcial:` instead of dying at the caller's timeout. `--pr` and `--base` open stage 2 with one cheap call to the first profile of the ladder (prompt `Responda só com a palavra OK.`), through the same gates, out of `calls[]` and of every counter; **`KP_REVIEW_PHASED_PROBE=0`** turns it off. Right after `- **counters:**` the report shows, when they apply: `- tier <perfil>: <c> chamada(s), <k> ok, <s>s[; disjuntor aberto (<classe>)]`, `- reserva usada: <perfis>`, `- orçamento: <d>s de <o>s (<pct>% de <teto>s)[; esgotado]` and `- cobertura parcial: <n> pergunta(s) sem resposta (<motivo>=<k>, ...)`. `--baseline-report` ignores the tier and budget lines. **`KP_REVIEW_PHASED_CALL_CAP_PCT`** (1..100, default 100 since keen-platypus#533; the earlier 25 was an unmeasured assumption that cut slow models such as hy3, 100-200 s per question) caps each question to an external profile at that share of the budget, at least 1 s, and **`KP_REVIEW_PHASED_PROBE_CAP_PCT`** (1..100, default 10) the probe (keen-platypus#530). The cap exists only with a budget and never for a local profile (a cold local model keeps the long timeout). A call cut by it is a `timeout` for the breaker and logs `cortada pelo teto por chamada (<c>s)`; a question cut by it is repeated once on the same profile, in a new session and before the next tier, when a whole cap is still left in the budget (`; nova tentativa no mesmo perfil (2 de 2)`); the probe is never repeated and there is never a third try. Unanswered, the question is `call_capped`, which puts `budget_exhausted` in `outcome.reasons`. `100`, the default, is the behaviour before the cap. In a run with a cut, the line `- teto por chamada: <k> chamada(s) cortada(s), <r> repetida(s) (perfil externo <c>s, sonda <p>s)` follows `- orçamento:`, and `--baseline-report` ignores it too. `KP_REVIEW_PHASED_MAX_OUTPUT_BYTES` (65536..67108864, default 8388608) caps the stdout and stderr of each harness child of the pool (keen-platypus#533): past it the child is killed, its output is dropped unread and the call fails as `harness_error` (`saída do harness passou de <cap> bytes`), with no retry on the same profile; the ladder goes to the next tier.

**Signals, outcome and chronic inconclusive (keen-platypus#499):** the `--json-out` report carries `signals[]` (every claim, capped claim and classified scanner finding, with the state it ended in), `unanswered[]` and `outcome` (conclusive or not, with enumerated reasons); see `docs/PHASED_REVIEW_REPORT_SCHEMA.md`. Each run appends one line (`v`, `at`, `mode`, `repo`, `conclusive`, `reason`; nothing else) to **`KP_REVIEW_PHASED_HISTORY`** (default `${XDG_STATE_HOME:-$HOME/.local/state}/kp/review-phased-history.jsonl`; `off` turns it off). When the last **`KP_REVIEW_PHASED_CHRONIC_N`** runs (2..50, default 3) were not conclusive for the same reason, the stdout says `- autodiagnóstico: inconclusivo crônico: <reason> nas últimas <N> rodadas; causa provável: <dica>`. It only informs: nothing runs again and the exit code does not change.
The runs closed by the tier-0 (`llm_not_run`) stay in the history but never count for it, and outside UNIX the history is off in silence, as with `off` (keen-platypus#503).

**Run log, refusals and the optional tier-0 (keen-platypus#504):** `--log-dir DIR` (an existing real directory) writes `DIR/kp-review-phased-<UTC>-p<pid>.jsonl`, one JSON line per tool or model call as soon as it ends and a last `outcome` line, with only enums, numbers and an allowlist of each command (never stdin, output, error text, environment or prompts); an unusable `--log-dir` exits 2. Every exit other than 0 before the outcome is computed ends the stdout with `kp-review-phased: refused reason=<reason>[ arg=<option>]` (for example `usage_error`, `ref_mismatch` when the checkout is not the PR head, `stage1_failed`, `tier0_required`), with the same exit code and no `--json-out`. The tier-0 (Remora) absent or without a license is a normal case: `outcome.tier0` and the stdout line `- tier-0: <state>[ (<cause>)]` say it, and the run is the same as with the tier-0 escalating. See `docs/PHASED_REVIEW_REPORT_SCHEMA.md`.

**Pre-PR local mode (`--base REF`):** after deterministic `kp-code-review` and optional tier-0 CLJ
(Sage Remora), KP runs the same harness ladder as `--pr` using `templates/kp-review-phased/base.json`
(candidates per changed file, validate/refute per claim). The markdown report lists claims and
verdicts; if no tier answers a row the report says **sem veredito** and the run exits **1** (never
“clean”). Tier-0 failures name a closed cause (missing `KP_SAGE_REMORA_DIR`, `clojure`, license,
timeout, Remora exit line, or unparsed JSON). `kp-health` adds an info-level group **tier-0
(CLJ/Remora)** with setup hints.

**Scenario — phased PR review (local profiles only, dry grounding):**

```bash
export KP_HARNESS_CMD=zero
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder
# Exit 0: final markdown report on stdout (progress on stderr); exit 1 if gh .../pulls/N/files fails before any LLM call or the run ends failed.
```

**Scenario — machine-readable report + opt-in PR comment (phased finding):**

```bash
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder \
  --json-out /tmp/kp-phased-report.json
kp-code-review-pr-comment --from-report /tmp/kp-phased-report.json --finding claim-1 --dry-run
# Prints TARGET: owner/repo#PR path:line and BODY: …; add --dry-run on summary with --summary instead of --finding.
# Omit --dry-run to post via gh (repo/PR/head_sha always taken from the report JSON).
```

**Scenario — triage one issue through the harness:**

```bash
kp-issue-triage --issue 258 --repo DataBoar/keen-platypus
# Same binary as kp-review-phased; untrusted issue body is fenced; external tier needs --allow-external-tier.
```

**Scenario — judge one recon finding line (TUI key `j` uses this shape):**

```bash
kp-validate-phased lab.example --finding "22/tcp open ssh OpenSSH 9.6p1" --answer-only
# Prints harness answer on stdout; non-zero if harness unreachable or transport misconfigured.
```

**Scenario — external cloud profile (explicit consent flag):**

```bash
kp-review-phased --pr 1 --repo OWNER/REPO --provider some-cloud-profile --allow-external-tier
# Or: KP_REVIEW_LADDER_ALLOW_EXTERNAL=1 kp-review-phased ... --provider ladder
```

KP has no HTTP model client of its own any more. `kp-review-phased`, `kp-issue-triage`, `kp-validate-phased`, `kp-review` and the TUI judges (key `j` on a finding or on a reviewed path, which run `kp-validate-phased <target> --finding <line> --answer-only` and `kp-review <path>`) all go through the harness; `tests/bats/kp_no_direct_llm_http.bats` fails on any new direct call. The reasoning control is the `effort` field of a matrix row and only works when the harness and the model honor it. Model note (recorded in the #212 (dev repo issues #212) thread): `lfm2.5:latest` is a thinking model that ignores `think:false` and `reasoning_effort:"none"` and leaks raw `<think>` into `content`; `qwen3.5:9b` honors `reasoning_effort` `none`.

`kp-review` is the phased ladder. A bare path, which used to be a single prompt, is refused (keen-platypus#390). The degenerate-answer check (`sem veredito`, `empty`, `markers`, `low_unique_ratio`, `no_target_ref`) still lives in the review unit and is covered by `TTestKpReview`.

---

## 5. No remaining bash on the main pipeline

Stage 1–3 plus the cutover wrappers above are Python shims over compiled natives. There is
**no** remaining bash tool on the security-recon main pipeline (Stage 3 `kp-cve-lookup` was
the last; now Go).

Signal is **opt-in**. Missing env → exit 3, not fake delivery.

---

## 6. Example mechanical output (shape, not a live scan)

Invalid target (Go `kp-recon` via shim) writes on stderr, for example:

```text
kp-recon: REJEITADO — "10.0.0.0/24" contém vírgula/asterisco/barra/espaço (padrão de múltiplos alvos ou CIDR)
```

(If the native binary was never built, the shim prints that the native binary was not found
instead — [TROUBLESHOOTING.md](TROUBLESHOOTING.md).)

Stage 1 header (success path):

```text
kp-recon: alvo validado = 127.0.0.1 (único, sem CIDR/wildcard/lista)
=== kp-recon (blue-team): 127.0.0.1 ===
kp-recon: RDAP omitido (alvo loopback/privado — registro público não aplica)
… nmap -sV --open output, redacted …
=== kp-recon: fim (alvo único: 127.0.0.1) ===
```

Stage 3 product lookup prints NVD CVE ids/severities or an explicit “no CVE found” line. Do not
treat a quiet empty page as success without reading that output.

---

## 7. Bestiary — what is real vs planned

### Sage triage (FPC; pipx `kp-sage-triage`)

`bin/kp-sage-triage` reads one finding JSON on **stdin** and prints JSON
(`triage_source` `embedded` or `sage-real`, `recommend_deep_test`, `summary`). The TUI calls it
with a short timeout; the line is **advisory**. **`S`** still confirms the legacy `kp-deep-test`.

| Env                        | Role                                                     |
| ---                        | ----                                                     |
| `KP_SAGE_ENDPOINT`         | Sage endpoint identifier/URL. Empty = Sage off.          |
| `KP_SAGE_LICENSE_JWT_FILE` | Path to a `.lic` file. Empty or missing file = Sage off. |
| `KP_SAGE_BIN`              | Sage binary (default `sage`)                             |
| `KP_SAGE_TIMEOUT`          | Seconds (default **10**)                                 |

`kp-license-check` verifies a grant JWT against the embedded Ed25519+ML-DSA anchor. `-require-grant keen-platypus` accepts only the value `licensed`. A release binary refuses `-ed25519-pub`, `-mldsa-pub`, and `KP_LICENSE_TEST_PUBKEY_OVERRIDE`, and it ignores `KP_LICENSE_CHECK_BIN`. `KP_SAGE_REMORA_DIR` still names the sage-remora checkout. The ignored hook exists only in a build with `-tags licensetest` or `-dKP_LICENSE_TEST_OVERRIDE`. `-h` says the same. The pre-flight is convenience. The gate is the service.

Both endpoint **and** a readable license file are required before Sage is attempted. KP runs the `kp-license-check` pre-flight first (embedded hybrid anchor and grant `keen-platypus`). It then passes only the JWT path (`SAGE_LICENSE_JWT_FILE`, and only when the caller did not set it) and never a public key. Sage Remora verifies that token with its own embedded anchor (sage-remora#74); `SAGE_LICENSE_ED25519_PUB` and `SAGE_LICENSE_MLDSA_PUB` are not set, overwritten, or unset by KP. Timeout, missing binary, or
non-zero Sage exit → **embedded** fallback (`triage_label` mentions Sage unavailable). No env
→ embedded with “Sage not configured”, and the Sage binary is **not** invoked.
The default of 10 seconds was set on 2026-10-06 from five cold
`clojure -M:run --persona code-review` runs after sage-remora `83a21a8` released the agent
pool (1.097, 1.087, 1.458, 1.759, and 2.576 s; max 2.576 s). It is the smallest multiple of
10 that is at least twice that max. A timeout escalates to the LLM and does not approve.

```bash
kp-license-check -token "$HOME/.config/databoar/license.jwt" -require-grant keen-platypus -json
# Exit 0 → grant OK; release build refuses caller-supplied -ed25519-pub / -mldsa-pub (see --help).
```

```bash
printf '%s' '{"finding_id":"KP-001","level":"error","message":"…","cve_id":"CVE-2024-6387"}' \
  | kp-sage-triage
```

This **is** a pipx entry after #169 (`kp-sage-triage`). Ferret is not this tool.

The Sage/Remora Clojure twins are not the adversarial skills/wrappers (Strix-like posture); the
difference and the escalation order are documented in
`docs/plans/PLAN_KP_CLJ_TWINS_VS_ADVERSARIAL_WRAPPERS.md` (see [documentation index](README.md#plans-and-pmo-english-only)).

### Faithful Ferret — planned

`docs/plans/DECISION_51-ferret-stage4-confirmation.md` / #150 (dev repo issues #150):
deterministic confirmation of CVE/version **facts** after enumeration. **No** KP dispatch or
operator env documented as live. Do not configure a Ferret JWT here and expect Stage 4 to call it.

### Latent Lynx (`kp-lynx-query`, FPC)

Index + KNN over past KP reports (#151 (dev repo issues #151) /
#169 (dev repo issues #169)). Fail-graceful: stdout is always
JSON; missing `pwsh` / `latent-lynx` yields `{"available":false,"reason":"…","hits":[]}` with
exit 0.

```bash
kp-lynx-query --query "OpenSSH CVE" [--top-k 5] [--reindex]
```

`kp-lynx-query` and the end-of-run indexing of `kp-striker` read the same two variables:

| Variable            | Values                                                                                                   |
| ---                 | ---                                                                                                      |
| `KP_LYNX_EMBEDDER`  | `mock` (default): deterministic, **not semantic**. `candle`: semantic, real model. Anything else: error  |
| `KP_LYNX_MODEL_DIR` | Local model directory. Required with `candle`; never downloaded. Ignored with `mock`                     |

KP always passes `--embedder` to `latent-lynx`, whose own default is `candle` since 0.1.0.
`candle` also needs a `latent-lynx` built with `--features candle`. With `mock`, stderr says the
search is not semantic, and so do the `kp-lynx-query` JSON (`"semantic": false`) and the
`kp-striker` summary. An invalid configuration is an error before `latent-lynx` runs, and it does
not delete the existing index.

An index keeps the embedder that wrote it, and `latent-lynx` refuses to mix. After changing
`KP_LYNX_EMBEDDER`, run `kp-lynx-query --reindex`; for `kp-striker`, point `KP_STRIKER_LYNX_DB` at
a new file.

In `kp-striker` the indexing is best-effort: a failure does not change the exit code, but it goes
to stderr and to the summary as `[lynx] NÃO INDEXADO`.

## 8. Behavior changes

Three fail-closed changes. For the first two, a missing or relative value is an error.

### `kp-publish` and `KP_PUBLISH_REPO_ALLOWLIST`

`kp-publish` posts a comment with `gh` only through `kpgit.TrustedTool`. A `gh` found inside the working directory is not executed.

`KP_PUBLISH_REPO_ALLOWLIST` is a comma-separated list of `OWNER/REPO`. Spaces around each name are ignored. The destination must match one name exactly.

An empty value, a value that is only spaces, or an unset variable refuses every destination. The comment is not posted. To allow one repository:

```bash
export KP_PUBLISH_REPO_ALLOWLIST='DataBoar/keen-platypus'
```

Several names:

```bash
export KP_PUBLISH_REPO_ALLOWLIST='DataBoar/keen-platypus,DataBoar/other'
```

A destination that is not on the list is refused. The error names the repository, not the comment body.

### `kp-striker` and `KP_REPO_ROOT`

`installRoot()` accepts `KP_REPO_ROOT` only when the value is an absolute path. An empty value, a value that is only spaces, and a relative value are errors. The install root is not derived from the current directory.

When the variable is absolute, the harness uses that directory. When it is empty or relative, a `bin/` directory in the checkout does not enter `PATH`.

`kp-striker` runs only with a valid install configuration. When `KP_REPO_ROOT` is absent, empty, blank or relative, it exits with code 2 and writes the reason to stderr. It does this before it creates a temp directory, starts a capture or runs a binary. `KP_ACP_BIN` is optional, but when it is set it must be an absolute path. A relative value or a bare name such as `kp-acp` also exits with 2.

This breaks one old habit. Running `kp-striker` from inside the checkout without `KP_REPO_ROOT` used to work by accident, because `go/kp-acp/kp-acp` and `bin/kp-*` were resolved from the current directory. The same applies to `kp-stage4 --confirm-escalate`, which passes its environment to `kp-striker`. Export `KP_REPO_ROOT` before you run either one.

The same rule covers the other two executables that `kp-striker` takes from the environment, `KP_OTEL_BIN` and `LYNX_BIN`: absent, or an absolute path. A relative value exits with 2, even with `KP_RUN_NO_OTEL=1`, and the binary it names never runs.

```bash
export KP_REPO_ROOT='/absolute/path/to/the/keen-platypus/checkout'
```

### Variables that name an executable

Each variable below is absent, or holds the absolute path of an executable file. A relative value or a
bare name used to resolve from the current directory, which may be a hostile checkout. Now it is an
error: exit 2, the reason on stderr, and nothing runs. There is no fallback to another binary
([ADR-0025](adr/ADR-0025-helper-binaries-absolute-or-path.md)).

| Variable                      | Read by                                | Relative value      | Absolute, but missing or not executable                                                                      |
| ---                           | ---                                    | ---                 | ---                                                                                                          |
| `KP_NATIVE_BIN`               | Python dispatcher (`bin/kp-*`)         | exit 2              | exit 2                                                                                                       |
| `KP_OTEL_BIN`                 | Python dispatcher and `kp-striker`     | exit 2              | dispatcher: exit 2. `kp-striker`: warning on stderr, and it runs without telemetry                           |
| `KP_STRIKER_BIN`              | `kp-stage4 --confirm-escalate`         | exit 2              | exit 2, and `kp-striker` is not started                                                                      |
| `KP_TEMPLATE_SCAN_NUCLEI_BIN` | `kp-template-scan`                     | exit 2              | exit 2                                                                                                       |

- `KP_RUN_NO_OTEL=1` does not excuse a relative `KP_OTEL_BIN`. The dispatcher then skips only the
  executable check.
- A pipx install that bundles the native binary uses the bundle and does not read `KP_NATIVE_BIN`.
