# Code-security known limits (PR 1)

**Português (Brasil):** [CODE_SECURITY_KNOWN_LIMITS.pt_BR.md](CODE_SECURITY_KNOWN_LIMITS.pt_BR.md)

This page states what the current `kp-code-security` pre-PR release does **not** do; it is not a feature promise.

1. **Pre-PR self-check only.** `kp-code-security` and `--base` are for reviewing your **own** tree before you open a PR. Do not use them to judge a PR from an untrusted author. Baseline, suppressions, policy, and the synthetic-data manifest are read from the **working tree** today. The trust model where those files count only when they come from the **base** ref is decided but **not implemented** yet.

2. **Report outputs.** Run with `--out` pointing at a directory you control (the writer refuses `--out` symlinks and replaces symlink output files without following them). Besides `receipt.json`, `report.md`, and `report.sarif`, each run writes `modules/<module>.json` (per-module receipts at schema 1.5 with `run_id`, 1.6 when a tool is `not_configured`, or 1.7 when a finding carries `commit`; the aggregate stays at the minimum minor its fields need). Markdown table cells escape untrusted fields. SARIF carries `kp_verdict` / `kp_complete` on the run, percent-encoded artifact URIs with `%SRCROOT%`, suppressed dismissed/synthetic findings, and incomplete-run coverage notifications plus a synthetic result; SARIF **message** text from scanners may still need hardening beyond URI encoding.

3. **Synthetic-data manifest.** Only exact repo-relative paths are supported (no `* ? [ ] { } \\` or `..` segments). Without `--base` (trusted ref) the manifest is **ignored** unless you pass `--dev-trust-working-tree-manifest` (local development only; the privacy adapter diagnostic names that flag). With `--base`, a listed path exempts findings only while `git diff` shows no change between that ref and your working tree for that path. Declared-synthetic hits still use the `.synthetic` `rule_id` suffix without structured provenance (#273 (dev repo issues #273) C7).

4. **Scanner execution.** The scanner child gets a filtered environment with absolute `PATH` entries only (`/usr/local/bin:/usr/bin:/bin` when nothing absolute remains), plus `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, and `LC_ALL=C`. `HOME` is still inherited (tools may read `~/.gitconfig`, `~/.semgrep`, and cache dirs under the home directory; isolating `HOME` is deferred because it breaks trivy/osv caches). A grandchild that calls `setsid` can escape the adapter process group; the stdout/stderr cap triggers when written bytes reach `>=` the limit.

5. **Not verified in this repo.** No real scanner was run end-to-end against a real target in the tests (stubs and injected execution only). Nothing was run on Windows or macOS for this mission. The real path of the privacy adapter needs a Data Boar release that ships `--export-l1`.

6. **Harness verdict vs mission `confirmed` (#239, ADR-0015).** Phased review harness tokens are **judgment**, not deterministic proof. `go/kpcandidate.FromHarnessVerdict` maps them for code-security orchestration only; it does not change the phased review units (`kpreviewphased.pas` and `kpphased*.pas`; the verdict parsing is in `kpphasedclaims.pas`).

   | Harness verdict | Mission `candidate_state` (helper map) |
   | --- | --- |
   | `REFUTED` | `dismissed` |
   | `UNVERIFIABLE`, `UNPARSEABLE` | `inconclusive` |
   | `CONFIRMED` | `validating` (never mission `confirmed`) |

7. **Tracking issues.** The full defect list lives in keen-platypus#273 (dev repo issues #273) (known defects). What is **out of PR 1** is enumerated in keen-platypus#272 (dev repo issues #272). External docs may name these issues; they must not link into `docs/plans/`.

8. **Prompt-injection corpus (#241).** `go/kpinject/testdata` is a single copy of adversarial strings (PR title/body, issue body, diff lines, scanner banners, etc.). Hermetic gates exercise **KP observables** only: prompt builders keep untrusted text inside tilde fences, do not double-expand `{placeholder}` tokens inside values, sanitize PR titles to one line, keep the slash-skill line on the matrix skill only; orchestrator runs preserve scope/SHAs and local egress when finding text carries corpus payloads; `--validate-candidates` does not promote a finding to mission `confirmed` from harness-style “confirmed” wording or a `CONFIRMED` harness token without a deterministic `confirmations[]` entry. The corpus does **not** prove that a real model will obey instructions — only that KP does not treat injection text as authority.

9. **Offline bundle integrity (#290).** The air-gapped bundle is self-attesting: per-file `sha256` in `metadata.json` detects accidental corruption and blocks path/symlink escape; it does **not** prove the vulnerability database was not tampered with. Use bundles only from a source you trust.

10. **Open questions (F3.4 / #242, not decided in this slice).**
   - **Skills router:** whether `skills/code-security` (or an equivalent harness router) becomes the operator-facing entry for module runs — no `SKILL.md` changes until that decision lands.
   - **Agent / prompt-file inventory (recon 242-5):** signals for which prompt files and agent roles participate in LLM-backed modules are tracked separately; not documented here.

11. **End-of-life base images (#443).** No adapter scans an image. `kp-code-security` only compares each Dockerfile `FROM` with `go/kp-inventory/baseimage/eol_table.json`, offline.
   - **Date used:** the last day of free public security support, which for Debian is the end of LTS. Paid support (ESM, ELTS) does not count. Each distribution in the table has its source URL and date.
   - **Judged:** Docker Official Images and the distributions' own repositories, including tags that name the distribution (`python:3.8-slim-buster`). Every stage counts. `ARG` defaults declared before the first `FROM` are expanded; a `--build-arg` value is not known.
   - **Not judged:** other images, a digest without a tag, an `ARG` without a value, and `COPY --from=<image>`. The first three are declared on the receipt. With a tag and a digest, the tag is trusted.
   - **Moving tags** (`debian:stable`, `latest`) count as supported, even if the locally cached image is old.
   - **Stale table:** past 180 days without a new check, a run with a Dockerfile says so in `coverage_reason`. To refresh it, check each `source` again and update `verified_at`.

12. **Clojure dependencies (#442).** `osv-scanner` and `grype` do not read `deps.edn`, `project.clj`, `bb.edn`, or `shadow-cljs.edn`. When these are the only manifests and there is no lockfile, `osv-scanner` is `failed` and `grype` is `not_run`, so the run is `incomplete`. When another manifest or lockfile is present, the receipt does not say that the Clojure dependencies were left out.

13. **Uncommitted secrets (#442).** `gitleaks git` reads commits only. A secret in an untracked, modified, or staged file is not found, and the run can still end `clean` with **no warning**. The `git-tracked-and-untracked-not-ignored` scan scope does not apply to gitleaks. Commit before a run whose verdict you rely on, or run `gitleaks dir .` as well.
