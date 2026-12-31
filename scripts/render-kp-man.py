#!/usr/bin/env python3
"""Write docs/man/*.1, docs/man/*.5, and contrib/bash-completion/keen-platypus from kp_cli_surface."""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts" / "lib"))
from kp_cli_surface import COMMANDS, PYPROJECT_SCRIPTS, assert_catalog_complete  # noqa: E402


def man1(cmd) -> str:
    lines = [
        f'.\\" {cmd.name}.1 — Keen Platypus public CLI (issue #199)',
        f'.TH {cmd.name.upper()} 1 "September 2026" "Keen Platypus" "User Commands"',
        ".SH NAME",
        f"{cmd.name} \\- {cmd.description.split('.')[0]}",
        ".SH SYNOPSIS",
        f".B {cmd.synopsis}",
        ".SH DESCRIPTION",
        cmd.description,
    ]
    if cmd.name == "kp-tui":
        lines += [
            ".P",
            "The TUI has no model client; it execs KP wrappers only. Phased LLM review always uses",
            ".BR kp-review-phased",
            "(never",
            ".BR kp-review ).",
            ".P",
            "Code-review mission entries: local path (\\fBkp-code-review\\fR), strong PR review",
            "(\\fBkp-review-phased --pr\\fR with \\fB--provider ladder\\fR), and pre-PR review",
            "(\\fBkp-review-phased --base REF\\fR). External tiers require an on-screen toggle",
            "(\\fBCtrl+E\\fR, default off); never enabled by environment alone.",
            ".P",
            "During phased runs the panel shows a stage strip, condensed harness lines, and the log path",
            "from the first second (append-only under",
            ".IR $XDG_STATE_HOME /kp/tui-runs/ ,",
            "mode 0600).",
            "On completion the TUI reads",
            ".B kp-review-phased",
            "\\fB--json-out\\fR (never scrapes prose): badge, counters, selectable findings, detail/log",
            "panes, and opt-in PR posting via",
            ".BR kp-code-review-pr-comment",
            "(\\fBc\\fR preview, \\fBP\\fR confirm; \\fBS\\fR summary).",
        ]
    lines += [
        ".P",
        "Python is a thin dispatcher (ADR-0008). Mission logic lives in the native binary.",
        "Authorized lab use only. Stage 5 / deep-test is opt-in and must not exploit.",
    ]
    if cmd.name == "kp-receipt-validate":
        lines += [
            "On success, stdout is one JSON object with",
            ".BR valid ,",
            ".BR verdict ,",
            ".B no_tool_failed",
            "(same boolean as library",
            ".BR Complete ()",
            "; vacuous when every tool is",
            ".BR not_applicable ),",
            ".BR has_findings ,",
            ".BR active_findings ,",
            "and",
            ".BR total_findings",
            "(includes dismissed rows). Gate automation on",
            ".BR verdict ,",
            "not on",
            ".B no_tool_failed",
            "alone. See docs/RECEIPT_SCHEMA.md.",
            ".P",
        ]
    if cmd.target_rule:
        lines += [".SH TARGET", cmd.target_rule]
    lines += [
        ".SH OPTIONS",
        ".TP",
        ".BR \\-h ,\\  \\-\\-help",
        "Print usage on stderr and exit.",
    ]
    if cmd.name == "kp-tui":
        lines.append("Any other argument is refused with exit status 2.")
    for f in cmd.flags:
        if f.name in ("-h", "--help"):
            continue
        troff_flag = f.name.replace("-", "\\-")
        lines += [".TP", f".B {troff_flag}"]
        if f.value:
            extra = " Requires a value."
            if f.values:
                extra += " One of: " + ", ".join(f.values) + "."
            if f.complete_file:
                extra += " Path completion is allowed; hostnames are never guessed."
            lines.append("Option." + extra)
        else:
            lines.append("Boolean flag. No silent default that widens scope.")
    lines += [
        ".SH ENVIRONMENT",
        ".B KP_NATIVE_BIN",
        "Override the native binary the Python shim execs.",
        ".P",
    ]
    if cmd.name == "kp-cve-lookup":
        lines += [
            ".B NVD_API_KEY",
            "Optional NVD API key sent as the",
            ".B apiKey",
            "header. Unset uses the public limit (5 requests / 30s) and the tool warns on stderr before the first query. A batch of several products can receive HTTP 429 without this key. Never commit the key. The variable does not change the exit status by itself.",
            ".P",
            ".B KP_KEV_SNAPSHOT",
            "Optional path to a CISA Known Exploited Vulnerabilities JSON catalog.",
            "Unset uses",
            ".I data/kev/known_exploited_vulnerabilities.json",
            "(catalogVersion 2026.10.02, released 2026-10-02, 1733 entries; sha256 in",
            ".IR data/kev/PIN )",
            "when the tool can see that file, and checks the pin.",
            "The tool never downloads the catalog.",
            "Each CVE gains a",
            ".B kev",
            "object:",
            ".IR in_kev ,",
            ".IR date_added ,",
            ".IR due_date ,",
            ".IR ransomware ,",
            ".I source",
            "(",
            ".B nvd",
            "or",
            ".BR snapshot ),",
            ".IR snapshot_version ,",
            "and",
            ".IR snapshot_age_days .",
            ".B in_kev",
            "is true, false, or the string unknown.",
            "true with source nvd comes from",
            ".I cisaExploitAdd",
            "on the NVD CVE 2.0 record already fetched.",
            "false means that verified snapshot omits the CVE.",
            "A missing file, a hash mismatch, or broken JSON yields unknown, never false.",
            "A CVE outside the KEV catalog is not proof that nobody is exploiting it.",
            ".I due_date",
            "is the CISA action date in the catalog, not a deadline for every operator.",
            ".P",
        ]
    if cmd.name == "kp-tui":
        lines += [
            ".B KP_REVIEW_LADDER_PROFILES",
            "Optional ladder profile list shown on phased review forms (see",
            ".BR kp (7)).",
            ".P",
        ]
    if cmd.name == "kp-code-review":
        lines += [
            "Unless already set in the environment,",
            ".B SEMGREP_SETTINGS_FILE",
            ",",
            ".B SEMGREP_LOG_FILE",
            ", and",
            ".B SEMGREP_ENABLE_VERSION_CHECK=0",
            "(disables the post-scan version check and its network call)",
            "apply for the semgrep section only;",
            "when unset,",
            ".B SEMGREP_SETTINGS_FILE",
            "and",
            ".B SEMGREP_LOG_FILE",
            "also point at files under a private mode-0700 temp directory,",
            "then all three are restored (issue #279, read-only",
            ".B HOME",
            "under harness sandboxes).",
            "A semgrep crash (Python traceback or line-anchored",
            ".B [ERROR] )",
            "is reported as an execution failure, not a lint finding.",
            ".P",
        ]
    if cmd.name == "kp-review":
        lines += [
            ".B KP_REVIEW_ROOT",
            "Checkout of the repository under review (same grounding rules as",
            ".BR kp-review-phased ).",
            "Stage 1 and the harness working directory use this tree; KP binaries and skills stay on the install root.",
            ".P",
            "A bare path is a usage error. Review is the phased ladder only (keen-platypus#390).",
            ".P",
        ]
    if cmd.name == "kp-review-phased":
        lines += [
            ".B KP_REVIEW_ROOT",
            "Absolute path to the repository checkout under review. Grounding and Stage 1 scans use this",
            "tree instead of the Keen Platypus install root when set. For a pull request in another",
            "repository, the checkout is required:",
            ".B origin",
            "must match",
            ".B \\-\\-repo ,",
            "PR files must be present, and",
            ".B HEAD",
            "must equal the PR head SHA.",
            "Otherwise the run fails closed (repo_mismatch, checkout_missing, ref_mismatch).",
            "Unset: the install root next to the binary.",
            "See also",
            ".BR kp (7).",
            ".P",
            "Pass",
            ".B \\-\\-allow-external-tier",
            "on the",
            ".B kp-review-phased",
            "line (not only on",
            ".BR kp-validate-phased )",
            "to allow harness profiles marked external in the provider list; without it, external",
            "tiers are skipped (fail closed on egress).",
            ".P",
            ".B KP_REVIEW_PHASED_BREAKER_N",
            "Failures in a row of the same class that open a profile's breaker for the rest of the run",
            '(1..100, default 3). "usage limit has been reached" opens it on the first one (keen-platypus#498).',
            ".P",
            ".B KP_REVIEW_PHASED_DEADLINE_S",
            "The caller's deadline in seconds (1..604800), counted from the start of the run. Unset: no round",
            "budget. It also bounds stage 1: each file gets at most what is left; a stage 1 cut by it ends the",
            "run partial (exit 0) without stage 2 (keen-platypus#515).",
            ".P",
            ".B KP_REVIEW_PHASED_BUDGET_PCT",
            "Share of the deadline the LLM may use (1..100, default 80), counted from the end of stage 1 and",
            "never past the deadline. Spent, no new call is made and the run closes with its report and",
            '"cobertura parcial".',
            ".P",
            ".B KP_REVIEW_PHASED_CALL_CAP_PCT",
            "Per-call cap of a question to an external profile, in % of the budget (1..100, default 100",
            "since keen-platypus#533, when 25 was an unmeasured assumption; at least 1 s). Only with a",
            "budget, never for a local profile. A call cut by it is a timeout; it is repeated once on the",
            "same profile, before the next tier, when a whole cap is still left; never a third try.",
            "Unanswered, the question is call_capped. 100, the default, is the behaviour before the cap",
            "(keen-platypus#530).",
            ".P",
            ".B KP_REVIEW_PHASED_PROBE_CAP_PCT",
            "The same cap for the tier-1 probe to an external profile (1..100, default 10); the probe is never",
            "repeated (keen-platypus#530).",
            ".P",
            ".B KP_REVIEW_PHASED_STAGE1_PARALLEL",
            "How many kp-code-review run at once in stage 1 of",
            ".B \\-\\-pr",
            "(1..32; default min(8, CPUs); 1 is the serial run). The results are joined in file order, the same",
            "bytes as the serial run (keen-platypus#515).",
            ".P",
            ".B KP_REVIEW_PHASED_PARALLEL",
            "How many harness exec channels run LLM work at once after stage 1 (1..16; default 4 on",
            ".BR \\-\\-pr ,",
            "1 on",
            ".B \\-\\-base",
            "and issue modes). With P > 1 the coordinator multiplexes batch ladders and claim chains; the probe",
            "overlaps the first stage-2 wave. P = 1 is byte-identical to the serial path (keen-platypus#533).",
            ".P",
            ".B KP_REVIEW_PHASED_MAX_OUTPUT_BYTES",
            "Cap of the stdout and stderr of each harness child of the pool (65536..67108864, default",
            "8388608; anything else is the default). Past it the child is killed, its output is dropped unread",
            "and the call fails as harness_error, with no retry on the same profile (keen-platypus#533).",
            ".P",
            ".B KP_REVIEW_PHASED_PROBE",
            "0 turns off the tier-1 probe of",
            ".B \\-\\-pr",
            "and",
            ".BR \\-\\-base .",
            ".P",
            ".B KP_REVIEW_PHASED_HISTORY",
            "History file of the autodiagnosis (off turns it off; keen-platypus#499). Default:",
            "${XDG_STATE_HOME:-$HOME/.local/state}/kp/review-phased-history.jsonl.",
            "Outside UNIX the history is off. Runs closed by the tier-0 (llm_not_run) never count (keen-platypus#503).",
            ".P",
            ".B \\-\\-log-dir DIR",
            "An existing real directory where each run writes kp-review-phased-<UTC>-p<pid>.jsonl: one JSON line",
            "per tool or model call and a last outcome line, only enums, numbers and an allowlist of each command",
            "(keen-platypus#504). An unusable directory exits 2.",
            ".P",
            ".B KP_REVIEW_PHASED_CHRONIC_N",
            "Runs in a row, not conclusive for the same reason, that print the chronic-inconclusive line",
            "(2..50, default 3). It only informs: nothing runs again.",
            ".P",
        ]
    if cmd.name == "kp-health":
        lines += [
            ".B KP_OLLAMA_URL",
            ".BR OLLAMA_URL ,",
            ".B KP_OPENAI_BASE_URL ,",
            ".B KP_INFERENCE_BACKEND",
            "(auto, ollama, openai-compat, llama-server) and",
            ".B \\-\\-json",
            "inference object (local endpoints only; non-local bases are not probed).",
            ".P",
        ]
    lines += [
        "Shared layout, review checkout, and tool variables: see",
        ".BR kp (7).",
        ".SH EXIT STATUS",
    ]
    if cmd.name == "kp-receipt-validate":
        lines += [
            "0 on success (valid receipt JSON on stdout).",
            "1 on invalid receipt input (schema, semantics, or unknown fields at a supported version).",
            "2 on usage errors.",
            "3 when schema_version is newer_minor or unsupported_major (see docs/RECEIPT_SCHEMA.md).",
        ]
    elif cmd.name == "kp-baseline":
        lines += [
            "0 on success.",
            "1 on validation, classify, or freeze errors (including refuse to overwrite baseline without --force).",
            "2 on usage errors.",
            "3 when schema_version is newer_minor or unsupported_major.",
        ]
    elif cmd.name == "kp-code-security":
        lines += [
            "0 when advisory policy allows the run outcome (including findings under advisory mode).",
            "1 when findings exceed gate threshold.",
            "2 on usage errors.",
            "3 when receipt input is invalid (report subcommand).",
            "4 when the run is incomplete because a tool failed, is not installed, is not authorized, or did not run. Never treated as clean.",
            "5 when the only coverage gap is not_configured (semgrep has no operator rules bundle). Complete it with --offline-bundle. A verified MANIFEST.sha256 bundle is the standard path. Rules shipped in the target repository are not equivalent.",
        ]
    elif cmd.name == "kp-cve-lookup":
        lines += [
            "0 when every NVD query returns HTTP 200. An empty vulnerability list with lookup_status ok is a real zero, not a failure.",
            "1 on usage errors.",
            "3 when a query fails (HTTP 429, network, or retries exhausted). lookup_status is failed or partial. Stdout is not a silent empty vulnerability list. A missing NVD_API_KEY alone does not select this exit.",
        ]
    elif cmd.name == "kp-review":
        lines += [
            "0 on success. Exit 2 when a bare path is given or the arguments are not a phased review.",
            "Non-zero on usage errors, missing binaries, or tool failure.",
            "Wrappers that fail-graceful (kp-lynx-query without Lynx) may still exit 0 with JSON available=false.",
        ]
    elif cmd.name == "kp-review-phased":
        lines += [
            "0 on success. Non-zero on usage errors, missing binaries, or tool failure.",
            "A candidates answer without a valid CLAIM line or explicit NO_CLAIMS is a format_error; when no",
            "candidates call succeeds, the run status is failed and the process exits non-zero, except in",
            ".B \\-\\-pr",
            "with stage 1 complete: then the status is partial and the exit 0, since the stage 1 findings are a",
            "result of their own (keen-platypus#515).",
            "An exit before stage 2 is a refusal: the last stdout line is",
            "kp-review-phased: refused reason=<reason>[ arg=<option>] and no report is written (keen-platypus#504).",
            "Wrappers that fail-graceful (kp-lynx-query without Lynx) may still exit 0 with JSON available=false.",
        ]
    else:
        lines += [
            "0 on success. Non-zero on usage errors, missing binaries, or tool failure.",
            "Wrappers that fail-graceful (kp-lynx-query without Lynx) may still exit 0 with JSON available=false.",
        ]
    lines += [
        ".SH SECURITY",
        "Single-target validation must not be weakened. Do not complete or expand target lists in the shell.",
        ".SH EXAMPLES",
        ".nf",
        cmd.synopsis,
        ".fi",
        ".SH SEE ALSO",
        ".BR kp (1),",
        ".BR kp (7),",
        ".BR kp-license (5),",
        "docs/USAGE.md, docs/man/README.md",
    ]
    return "\n".join(lines) + "\n"


def man5_license() -> str:
    return r""".\" kp-license.5 — real persistent license JWT path (issue #199)
.TH KP-LICENSE 5 "September 2026" "Keen Platypus" "File Formats"
.SH NAME
kp-license \- Data Boar / Sage license JWT path used by KP
.SH DESCRIPTION
Keen Platypus does not ship a product YAML config file.
The only persistent license file the wrappers look up by default is:
.P
.B $XDG_CONFIG_HOME/databoar/license.jwt
.P
If
.B XDG_CONFIG_HOME
is unset on Unix, the directory is
.B ~/.config
\&. Explicit env
.B KP_SAGE_LICENSE_JWT_FILE
(or related license-studio paths) overrides the default and must point at a real file
or Sage falls back to embedded triage (fail-closed, no crash).
KP runs
.B kp-license-check
before Sage (embedded hybrid anchor and grant keen-platypus, value licensed; a release build ignores KP_LICENSE_CHECK_BIN and still reads KP_SAGE_REMORA_DIR), passes only
.B SAGE_LICENSE_JWT_FILE
when the caller did not set it, and never a public key.
Sage Remora verifies with its own embedded anchor (sage-remora#74).
.SH FILES
.TP
.I $XDG_CONFIG_HOME/databoar/license.jwt
Default JWT when no override env is set (FPC CanonicalLicensePath).
.SH SEE ALSO
.BR kp (7),
.BR kp-sage-triage (1),
.BR kp-license-check (1)
"""


def man7() -> str:
    return r""".\" kp.7 — transversal environment (environ(7) style)
.TH KP 7 "September 2026" "Keen Platypus" "Conventions"
.SH NAME
kp \- Keen Platypus environment conventions
.SH DESCRIPTION
Command pages
.BR kp-* (1)
document only
.B KP_NATIVE_BIN
plus this pointer.
File layout for the license JWT is
.BR kp-license (5).
This page is the shared environment list.
Unset means the tool default, not a silent widening of scan scope.
.SH DISPATCH AND LAYOUT
.TP
.B KP_NATIVE_BIN
Absolute path of the native binary the Python shim execs for that command.
The path must be an executable regular file. A relative path or a file that is not
executable exits 2 and nothing runs. Unset: the shim searches the checkout candidates
for that tool.
.TP
.B KP_BIN
Directory that holds the
.B kp-*
wrappers (usually
.I <repo>/bin\fR).
Review and validate tools treat its parent as the Keen Platypus install root
(skills and sibling binaries). The TUI resolves allowlisted tool names under this
directory. Unset: derive the root from the running binary.
.TP
.B KP_REVIEW_ROOT
Checkout under review. Grounding and Stage 1 scans use this tree, not the
Keen Platypus install, when the variable is set (cross-repo review).
Full grounding still requires that checkout's
.B origin
to match
.B \-\-repo
and, for a pull request, HEAD to match the PR head.
Unset: the install root next to the binary.
.SH ZERO-REVIEW
.BR zero-review (1)
is retired. It prints the phased command and exits 2. It does not start a
session and there is no single-prompt review (keen-platypus#390). Review is
.BR kp-review (1)
or
.BR kp-review-phased (1).
.B zero
still keeps exactly one active provider. Keen Platypus does not switch providers
and does not fall back from one to another.
.TP
.B KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL
The retired command does not install skills. Prefer
.BR kp-harness-setup (1)
for an explicit install.
.SH REVIEW LADDER
.TP
.B KP_REVIEW_LADDER_ALLOW_EXTERNAL
Set to 1 to allow the strong PR review ladder to leave the local Ollama tier
(same consent as
.B \-\-allow\-external\-tier\fR).
Unset: external tiers fail closed.
.SH RECON AND SCANNERS
.TP
.B KP_RECON_NMAP_TIMEOUT
Seconds for nmap in kp-recon. Default 60.
.TP
.B KP_RECON_RDAP_TIMEOUT
Seconds for RDAP. Default 15.
.TP
.B KP_RECON_RDAP
Set to 0 to disable RDAP.
.TP
.B KP_RECON_BIN
Absolute path of the
.B kp-recon
binary when FPC tools spawn it
(\fBkp-validate\fR,
.B kp-validate-phased
without
.B \-\-finding\fR).
Unset: repo native under
.I go/kp-recon/kp-recon\fR
(not a same-named file on
.BR PATH ).
Relative values are rejected.
.TP
.B KP_CODE_REVIEW_BIN
Absolute path of the
.B kp-code-review
binary when FPC review tools spawn it in Stage 1
(\fBkp-review\fR,
.B kp-review-phased,
.B kp-issue-triage).
Unset: repo native under
.I fpc/kp-code-review/kp_code_review\fR
(not a same-named file on
.BR PATH ).
Relative values are rejected.
.TP
.B KP_ZERO_RECON_NMAP_TIMEOUT
Deprecated alias of
.BR KP_RECON_NMAP_TIMEOUT .
kp-recon warns when it is set.
.TP
.B KP_VULN_SCAN_WHATWEB_TIMEOUT
Seconds for whatweb in kp-vuln-scan. Default 20.
.TP
.B KP_VULN_SCAN_CURL_TIMEOUT
Seconds for curl in kp-vuln-scan. Default 8.
.TP
.B KP_VULN_SCAN_NIKTO_TIMEOUT
Seconds for nikto in kp-vuln-scan. Default 120.
.TP
.B KP_VULN_SCAN_PANEL_TIMEOUT
Seconds for the panel probe in kp-vuln-scan.
.TP
.B KP_VULN_SCAN_TLS_TIMEOUT
Seconds for the TLS probe in kp-vuln-scan.
.TP
.B KP_VULN_SCAN_TSHARK
Set to 1 to opt in to the tshark TLS check on kp-vuln-scan.
.TP
.B KP_ZERO_VULN_SCAN_CURL_TIMEOUT
Deprecated alias. kp-vuln-scan warns when it is set.
.TP
.B KP_TSHARK_BIN
tshark binary for kp-passive-recon.
.TP
.B KP_PASSIVE_RECON_TIMEOUT_MS
Capture timeout for kp-passive-recon, in milliseconds.
.TP
.B KP_CRED_CHECK_CONFIRM
Set to 1 to confirm the single POST (same as \-\-confirmo\-teste\-unico).
.TP
.B KP_TEMPLATE_SCAN_TEMPLATES
Template catalog directory. Empty catalog fails closed; the tool does not download templates.
.TP
.B KP_TEMPLATE_SCAN_TSHARK_EXFIL
Set to 1 to capture DNS during kp-template-scan.
.TP
.B KP_TEMPLATE_SCAN_TSHARK_IFACE
Capture interface. Default: try any, then lo.
.TP
.B KP_TEMPLATE_SCAN_TSHARK_DURATION_SEC
Capture duration. Default 20.
.SH SAGE, LYNX, DEEP-TEST
.TP
.B KP_SAGE_ENDPOINT
Sage endpoint. Empty = Sage off.
.TP
.B KP_SAGE_LICENSE_JWT_FILE
Path to a license file. Empty or missing file = Sage off.
Overrides the default path in
.BR kp-license (5).
.TP
.B KP_SAGE_BIN
Sage binary. Default sage.
.TP
.B KP_SAGE_TIMEOUT
Seconds. Default 10.
Measured 2026-10-06 after sage-remora 83a21a8 released the agent pool: five cold runs, max 2.576s.
Default is twice that max, rounded up to the next multiple of 10.
A timeout escalates; it does not approve.
.TP
.B KP_LYNX_BIN
latent-lynx binary for kp-lynx-query.
.TP
.B KP_LYNX_DB
SQLite path for the Lynx index. Not a KP-owned schema.
.TP
.B KP_DEEP_TEST_STRIX_BIN
strix binary for kp-deep-test. Unset: PATH.
.SH HARNESS, NOTIFY, OTEL
.TP
.B KP_HARNESS_CMD
Harness binary for Layer A. Default zero.
.TP
.B KP_HARNESS_EXEC_SUBCOMMAND
Subcommand. Default exec.
.TP
.B KP_LAYER_A_HARNESS_EXTRA_ARGS
Optional space-separated arguments appended after \-m. Opaque passthrough.
.TP
.B KP_RECON_AUDIENCE_OUT_DIR
Output directory for kp-recon-export-audience.
.TP
.B KP_INSTALL_CONFIRM
Set to 1 so kp-health \-\-install\-missing proceeds in CI (same role as \-\-yes).
.TP
.B KP_WEBHOOK_URLS
Comma-separated webhook URLs for kp-notify-webhook. Example hosts only in docs.
.TP
.B KP_WEBHOOK_URLS_FILE
File of webhook URLs, one per line.
.TP
.B KP_WEBHOOK_TIMEOUT
Seconds. Default 15. Missing URL is exit 3, not a silent skip.
.TP
.B OTEL_EXPORTER_OTLP_ENDPOINT
OTLP endpoint for kp-otel. Missing endpoint is exit 3.
.TP
.B OTEL_EXPORTER_OTLP_CERTIFICATE
Path to a PEM CA file for HTTPS collectors with a private CA (OpenTelemetry standard).
Invalid or missing file logs a warning; the wrapped command still runs.
.SH SEE ALSO
.BR kp (1),
.BR zero-review (1),
.BR kp-license (5),
docs/USAGE.md
"""


def bash_completion() -> str:
    tools = " ".join(PYPROJECT_SCRIPTS)
    parts = [
        "# Bash completion for Keen Platypus public CLI (issue #199).",
        "# Source:  source contrib/bash-completion/keen-platypus",
        "# Install: copy to /etc/bash_completion.d/ or ~/.local/share/bash-completion/completions/",
        "# Never completes target hostnames/IPs/CIDR. File completion only on documented path flags.",
        "",
        f"_kp_tools='{tools}'",
        "",
        "_kp_comp_from_words() {",
        "  local cur",
        '  cur="${COMP_WORDS[COMP_CWORD]}"',
        '  COMPREPLY=( $(compgen -W "$1" -- "$cur") )',
        "}",
        "",
        "_kp_file_or_flag() {",
        "  local cur prev flags",
        '  cur="${COMP_WORDS[COMP_CWORD]}"',
        '  prev="${COMP_WORDS[COMP_CWORD-1]}"',
        '  flags="$1"',
        '  files="$2"',
        '  case "$prev" in',
        '    $files) COMPREPLY=( $(compgen -f -- "$cur") ); return ;;',
        "  esac",
        '  COMPREPLY=( $(compgen -W "$flags" -- "$cur") )',
        "}",
        "",
        "_kp_umbrella() {",
        "  if [[ ${COMP_CWORD} -eq 1 ]]; then",
        '    _kp_comp_from_words "$_kp_tools"',
        "    return",
        "  fi",
        '  local tool="${COMP_WORDS[1]}"',
        '  if declare -F "_${tool//-/_}" >/dev/null; then',
        '    "_${tool//-/_}"',
        "  fi",
        "}",
        "",
    ]
    for name, cmd in COMMANDS.items():
        if name == "kp":
            continue
        fn = name.replace("-", "_")
        flag_words = []
        file_prev = []
        enum_map = []
        for f in cmd.flags:
            flag_words.append(f.name)
            if f.complete_file:
                file_prev.append(f.name)
            if f.values:
                enum_map.append((f.name, " ".join(f.values)))
        flag_s = " ".join(flag_words)
        file_s = "|".join(file_prev) if file_prev else " "
        parts.append(f"_{fn}() {{")
        if enum_map:
            parts.append("  local cur prev")
            parts.append('  cur="${COMP_WORDS[COMP_CWORD]}"')
            parts.append('  prev="${COMP_WORDS[COMP_CWORD-1]}"')
            parts.append('  case "$prev" in')
            for flag, vals in enum_map:
                parts.append(
                    f"    {flag}) COMPREPLY=( $(compgen -W '{vals}' -- \"$cur\") ); return ;;"
                )
            if file_prev:
                parts.append(
                    f'    {"|".join(file_prev)}) COMPREPLY=( $(compgen -f -- "$cur") ); return ;;'
                )
            parts.append("  esac")
            parts.append(f'  COMPREPLY=( $(compgen -W "{flag_s}" -- "$cur") )')
        elif file_prev:
            parts.append(f'  _kp_file_or_flag "{flag_s}" "{file_s}"')
        else:
            parts.append(f'  _kp_comp_from_words "{flag_s}"')
        parts.append("}")
        parts.append("")
    for name in PYPROJECT_SCRIPTS:
        if name == "kp":
            parts.append("complete -F _kp_umbrella kp")
            continue
        fn = name.replace("-", "_")
        parts.append(f"complete -F _{fn} {name}")
    parts.append("")
    return "\n".join(parts)


def main() -> int:
    assert_catalog_complete()
    man_dir = ROOT / "docs" / "man"
    man_dir.mkdir(parents=True, exist_ok=True)
    for name in PYPROJECT_SCRIPTS:
        (man_dir / f"{name}.1").write_text(man1(COMMANDS[name]), encoding="utf-8")
    (man_dir / "kp-license.5").write_text(man5_license(), encoding="utf-8")
    (man_dir / "kp.7").write_text(man7(), encoding="utf-8")
    comp = ROOT / "contrib" / "bash-completion" / "keen-platypus"
    comp.parent.mkdir(parents=True, exist_ok=True)
    comp.write_text(bash_completion(), encoding="utf-8")
    print(
        f"render-kp-man: {len(PYPROJECT_SCRIPTS)} man1 + kp-license.5 + kp.7 + bash completion"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
