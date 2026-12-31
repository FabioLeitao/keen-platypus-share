"""Public CLI surface for man(1)/man(5) and Bash completion (keen-platypus#199).

Must stay aligned with pyproject [project.scripts] and real wrapper usage strings.
Do not list invented config files. Target values are never completed.
"""

from __future__ import annotations

from dataclasses import dataclass

# Must match pywrap/pyproject.toml [project.scripts] keys.
PYPROJECT_SCRIPTS = (
    "kp",
    "kp-tui",
    "kp-recon",
    "kp-layer-c",
    "kp-redact",
    "kp-notify-webhook",
    "kp-notify-signal",
    "kp-otel",
    "kp-health",
    "kp-doctor",
    "kp-status",
    "kp-harness-setup",
    "zero-review",
    "kp-layer-a",
    "kp-stage45",
    "kp-passive-recon",
    "kp-deep-test",
    "kp-sage-triage",
    "kp-lynx-query",
    "kp-review",
    "kp-review-clj-tier0",
    "kp-review-phased",
    "kp-issue-triage",
    "kp-inventory",
    "kp-baseline",
    "kp-config-guard",
    "kp-code-security",
    "kp-recon-export",
    "kp-recon-export-audience",
    "kp-code-review",
    "kp-code-review-pr-comment",
    "kp-cred-check",
    "kp-publish",
    "kp-validate",
    "kp-validate-phased",
    "kp-vuln-scan",
    "kp-template-scan",
    "kp-cve-lookup",
    "kp-stage4",
    "kp-license-check",
    "kp-receipt-validate",
    "kp-release-verify",
)


@dataclass(frozen=True)
class Flag:
    name: str
    value: bool = False
    values: tuple[str, ...] = ()
    complete_file: bool = False


@dataclass(frozen=True)
class Command:
    name: str
    synopsis: str
    description: str
    flags: tuple[Flag, ...] = ()
    target_rule: str = ""
    see_also: str = "USAGE.md"


COMMANDS: dict[str, Command] = {
    "kp": Command(
        "kp",
        "kp TOOL [ARGS]",
        "Umbrella dispatcher: locate the native binary and exec TOOL. No mission logic.",
        (Flag("--help"),),
    ),
    "kp-tui": Command(
        "kp-tui",
        "kp-tui",
        "Bubble Tea TUI for security-recon / code-review stages (phased LLM via kp-review-phased only). Stage 5 is opt-in.",
        (Flag("--help"),),
    ),
    "kp-recon": Command(
        "kp-recon",
        "kp-recon TARGET",
        "Stage 1 nmap wrapper. Single authorized host or IP.",
        (Flag("-h"), Flag("--help")),
        target_rule="Single hostname or IP. No URL scheme, port suffix, CIDR, wildcard, or list.",
    ),
    "kp-vuln-scan": Command(
        "kp-vuln-scan",
        "kp-vuln-scan TARGET [--nmap-output FILE] [--tshark-tls-verify]",
        "Stage 2 whatweb/curl/nikto (and optional TLS tshark). Single authorized host or IP.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--nmap-output", value=True, complete_file=True),
            Flag("--tshark-tls-verify"),
        ),
        target_rule="Single hostname or IP only. No URL scheme, port suffix, CIDR, wildcard, or target list.",
    ),
    "kp-cve-lookup": Command(
        "kp-cve-lookup",
        "kp-cve-lookup (--product NAME --version VER | --cpe23 CPE | --keyword TEXT | --batch)",
        "Stage 3 NVD lookup. No silent defaults for product/version. Annotates CISA KEV membership from the NVD record or the pinned local snapshot. A CVE outside that catalog is not proof that nobody is exploiting it.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--product", value=True),
            Flag("--version", value=True),
            Flag("--vendor", value=True),
            Flag("--update", value=True),
            Flag("--cpe23", value=True),
            Flag("--keyword", value=True),
            Flag("--json"),
            Flag("--limit", value=True),
            Flag("--batch"),
        ),
    ),
    "kp-stage4": Command(
        "kp-stage4",
        "kp-stage4 --cve FILE --evidence RELATIVE_PATH [--recon FILE] [--vuln FILE] [--snapshot-sha HEX] [--confirm-escalate --target HOST]",
        "Stage 4 join of CVE ids already present in the lookup file. Emits kp-finding.v1. Does not judge exploitability. The gate to kp-striker needs all three: the --confirm-escalate flag, a grounded finding (a CVE id present in the lookup and in the --recon or --vuln text), and one --target host. A confirmed run that misses any of them exits 2 and does not start kp-striker. kp-striker called directly has no gate: use it only on an authorized target.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--cve", value=True, complete_file=True),
            Flag("--evidence", value=True),
            Flag("--recon", value=True, complete_file=True),
            Flag("--vuln", value=True, complete_file=True),
            Flag("--snapshot-sha", value=True),
            Flag("--schema", value=True, complete_file=True),
            Flag("--confirm-escalate"),
            Flag("--target", value=True),
        ),
    ),
    "kp-code-review": Command(
        "kp-code-review",
        "kp-code-review [--issue N --repo OWNER/REPO] PATH | --set LIST [--root DIR]",
        "Static/semgrep review of a file or directory. Not Strix; not exploitation. "
        "With --set LIST (NUL-separated absolute paths of regular files in one git tree), "
        "semgrep runs once per group (rust, python, default) and gitleaks once over the list (5.36). "
        "--root DIR (only with --set) takes a private directory outside git instead of the git toplevel: "
        "no clone, one gitleaks dir DIR without history (the --diff-only head files).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--issue", value=True),
            Flag("--repo", value=True),
            Flag("--set", value=True, complete_file=True),
            Flag("--root", value=True, complete_file=True),
        ),
        target_rule="Local path (file or directory), not a live host.",
    ),
    "zero-review": Command(
        "zero-review",
        "zero-review",
        "Retired. Prints the phased command and exits 2. Does not start a session and has no single-prompt mode (keen-platypus#390).",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-deep-test": Command(
        "kp-deep-test",
        "kp-deep-test --target ALVO --scope diff|full --budget-usd USD --max-turns N [--instruction TEXT]",
        "Opt-in Stage 5 Strix wrapper. Existing local path uses -t (white-box); host/URL uses -n.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--target", value=True, complete_file=True),
            Flag("--scope", value=True, values=("diff", "full")),
            Flag("--budget-usd", value=True),
            Flag("--max-turns", value=True),
            Flag("--instruction", value=True),
        ),
        target_rule="Authorized host/URL, or an existing local path. Missing path-shaped values are errors, not hosts.",
    ),
    "kp-layer-c": Command(
        "kp-layer-c",
        "kp-layer-c [--target HOST] [--fingerprint FILE] [findings.json]",
        "Layer C mechanical checks on Stage 4 findings JSON.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--target", value=True),
            Flag("--fingerprint", value=True, complete_file=True),
        ),
    ),
    "kp-redact": Command(
        "kp-redact",
        "kp-redact < INPUT",
        "Fail-closed stdin to stdout secret redaction (Go RE2).",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-notify-webhook": Command(
        "kp-notify-webhook",
        "kp-notify-webhook [--stage N] MESSAGE",
        "Optional webhook fan-out. Missing config is warn-only.",
        (Flag("-h"), Flag("--help"), Flag("--stage", value=True)),
    ),
    "kp-notify-signal": Command(
        "kp-notify-signal",
        "kp-notify-signal [--stage N] MESSAGE",
        "Optional Signal notify. Requires configured recipients.",
        (Flag("-h"), Flag("--help"), Flag("--stage", value=True)),
    ),
    "kp-otel": Command(
        "kp-otel",
        "kp-otel [ARGS]",
        "Optional OpenTelemetry sidecar helper (Rust).",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-health": Command(
        "kp-health",
        "kp-health [--json] [--target HOST [--port N] [--http|--https]] "
        "[--mark-scan-ok] [--install-missing [--yes] [--dry-run]]",
        (
            "Lab health checks (harness, inference, native binaries). Skill hash lives in kp-doctor. "
            "With --target, adds DNS/TCP and optional HTTP(S) probes for one authorized host. "
            "--mark-scan-ok writes the current UTC timestamp (ISO-8601 Z) to the last-scan-ok "
            "state file under KP_HEALTH_STATE_DIR (default ~/.local/share/kp-health/last-scan-ok), "
            "replacing any prior marker. "
            "--install-missing installs missing host deps (zero, then ollama, then grype) via kpinstall; "
            "lynis, oscap, and SCAP content are offered only when KP_HOST_POSTURE=1. "
            "on a TTY you must confirm (s/N) unless --yes or KP_INSTALL_CONFIRM=1; "
            "--dry-run prints planned install commands without running them. "
            "No downloaded script for the posture tools. "
            "Harness checks use KP_HARNESS_CMD (default zero); the exec --plan --list-tools probe "
            "and installing the harness exist only for zero, and are info or a hint for any other "
            "harness."
        ),
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--json"),
            Flag("--target", value=True),
            Flag("--port", value=True),
            Flag("--http"),
            Flag("--https"),
            Flag("--mark-scan-ok"),
            Flag("--install-missing"),
            Flag("--yes"),
            Flag("--dry-run"),
        ),
    ),
    "kp-doctor": Command(
        "kp-doctor",
        "kp-doctor [--json]",
        "Compare declared lab controls with what this host can enforce. "
        "Exit 1 on a contradiction. Does not install and does not probe a scan target. "
        "Optional Pipelock is info when absent; KP_PIPELOCK_REQUIRED=1 promotes that absence to fail. "
        "oscap and lynis audit this host, not a repository; without KP_HOST_POSTURE=1 the doctor "
        "prints one info line and does not install them. "
        "Harness probes use KP_HARNESS_CMD (default zero). Only known harnesses have a version "
        "rule: zero needs X.Y.Z >= 0.10.0 or the legacy hdrtimeout/acpusage build suffix. Any other "
        "harness is info: usage and header timeout are confirmed only by the report (tokens=n/d "
        "means no usage). Model-free probes: <harness> acp --help, and <harness> <sub> --help when "
        "KP_HARNESS_EXEC_SUBCOMMAND is set, must exit 0 with that subcommand's own help.",
        (Flag("-h"), Flag("--help"), Flag("--json")),
    ),
    "kp-status": Command(
        "kp-status",
        "kp-status [--json]",
        "Read-only photo of the effective local KP state. Exit 0 when the photo prints. "
        "Does not probe a scan target and does not install. Without KP_HOST_POSTURE=1 the photo "
        "names that switch instead of probing oscap and lynis.",
        (Flag("-h"), Flag("--help"), Flag("--json")),
    ),
    "kp-harness-setup": Command(
        "kp-harness-setup",
        "kp-harness-setup [--dry-run] [--json] [--install-deps [--yes]]",
        "Copy skills into the harness store. --install-deps is TTY unless --yes. "
        "The harness is KP_HARNESS_CMD (default zero). Skills are installed with zero skills add "
        "and --install-deps installs only zero; with any other harness each skill is info and a "
        "missing harness fails naming it.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--dry-run"),
            Flag("--json"),
            Flag("--install-deps"),
            Flag("--yes"),
        ),
    ),
    "kp-layer-a": Command(
        "kp-layer-a",
        "kp-layer-a --from-layer-c FILE [--target HOST] [--model NAME] [--dry-run]",
        "Layer A judgment pass after Layer C. Harness extra args stay opaque.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--from-layer-c", value=True, complete_file=True),
            Flag("--target", value=True),
            Flag("--model", value=True),
            Flag("--dry-run"),
        ),
    ),
    "kp-stage45": Command(
        "kp-stage45",
        "kp-stage45 --findings FILE [--target HOST] [--fingerprint FILE] [--layer-c-only] [--model NAME] [--dry-run]",
        "Stage 4.5 orchestrator (Layer C then optional Layer A).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--findings", value=True, complete_file=True),
            Flag("--target", value=True),
            Flag("--fingerprint", value=True, complete_file=True),
            Flag("--layer-c-only"),
            Flag("--model", value=True),
            Flag("--dry-run"),
        ),
    ),
    "kp-passive-recon": Command(
        "kp-passive-recon",
        "kp-passive-recon IFACE [COUNT]",
        "Opt-in tshark listen on a local interface (#77 level 2). Not default recon.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-sage-triage": Command(
        "kp-sage-triage",
        "kp-sage-triage < finding.json",
        "Optional Sage triage with embedded fallback when Sage is unset.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-lynx-query": Command(
        "kp-lynx-query",
        "kp-lynx-query --query TEXT [--top-k N] [--reindex]",
        "KNN over a local Lynx DB. Missing engine returns available=false, exit 0.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--query", value=True),
            Flag("--top-k", value=True),
            Flag("--reindex"),
        ),
    ),
    "kp-review": Command(
        "kp-review",
        "kp-review --pr N --repo OWNER/REPO | --base REF [--repo OWNER/REPO]",
        "Phased review, the same ladder as kp-review-phased. A bare path is refused. There is no single-prompt mode (keen-platypus#390).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--repo", value=True),
            Flag("--pr", value=True),
            Flag("--base", value=True),
            Flag("--provider", value=True),
            Flag("--allow-external-tier"),
            Flag("--diff-only"),
            Flag("--json-out", value=True, complete_file=True),
        ),
    ),
    "kp-review-clj-tier0": Command(
        "kp-review-clj-tier0",
        "kp-review-clj-tier0  # JSON stdin",
        "Tier-0 Sage Remora gate for review (issue #211); stdin JSON, stdout gate result.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-review-phased": Command(
        "kp-review-phased",
        "kp-review-phased --pr N --repo OWNER/REPO | --base REF [--repo OWNER/REPO]",
        "Phased review through the harness: GitHub PR (--pr), pre-PR local diff (--base REF...HEAD, #233), scanners, tier-0 CLJ, then a question matrix (#212).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--repo", value=True),
            Flag("--pr", value=True),
            Flag("--base", value=True),
            Flag("--provider", value=True),
            Flag("--model", value=True),
            Flag("--pass-id", value=True),
            Flag("--baseline-report", value=True, complete_file=True),
            Flag("--allow-external-tier"),
            Flag("--diff-only"),
            Flag("--json-out", value=True, complete_file=True),
            Flag("--receipt", value=True, complete_file=True),
        ),
    ),
    "kp-issue-triage": Command(
        "kp-issue-triage",
        "kp-issue-triage --issue N --repo OWNER/REPO",
        "GitHub issue triage through the harness: optional path scan, tier-0 CLJ, then a question matrix (the issue text is untrusted data) (#212).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--repo", value=True),
            Flag("--issue", value=True),
            Flag("--scan-path", value=True, complete_file=True),
            Flag("--provider", value=True),
            Flag("--model", value=True),
            Flag("--pass-id", value=True),
            Flag("--baseline-report", value=True, complete_file=True),
            Flag("--allow-external-tier"),
            Flag("--diff-only"),
        ),
    ),
    "kp-recon-export": Command(
        "kp-recon-export",
        "kp-recon-export --target NAME --file REPORT.md [--duration Xs] [--tool CMD]",
        "Wrap a recon markdown report with frontmatter.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--target", value=True),
            Flag("--file", value=True, complete_file=True),
            Flag("--duration", value=True),
            Flag("--tool", value=True),
        ),
    ),
    "kp-recon-export-audience": Command(
        "kp-recon-export-audience",
        "kp-recon-export-audience --target NAME --file REPORT.md [--out-dir DIR] [--format md]",
        "Audience-split export of a recon report.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--target", value=True),
            Flag("--file", value=True, complete_file=True),
            Flag("--out-dir", value=True, complete_file=True),
            Flag("--format", value=True, values=("md",)),
        ),
    ),
    "kp-code-review-pr-comment": Command(
        "kp-code-review-pr-comment",
        "kp-code-review-pr-comment --pr N --repo OWNER/REPO [options] | --from-report PATH ...",
        "Opt-in PR comment: scanner anchor (--path/--line/--target) or phased report (--from-report, --finding | --summary). Never default.",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--pr", value=True),
            Flag("--repo", value=True),
            Flag("--path", value=True, complete_file=True),
            Flag("--line", value=True),
            Flag("--target", value=True, complete_file=True),
            Flag("--from-report", value=True, complete_file=True),
            Flag("--finding", value=True),
            Flag("--summary"),
            Flag("--dry-run"),
        ),
    ),
    "kp-cred-check": Command(
        "kp-cred-check",
        "kp-cred-check --target HOST [options]",
        "Named opt-in credential check (not default Stage 2).",
        (Flag("-h"), Flag("--help"), Flag("--target", value=True)),
    ),
    "kp-publish": Command(
        "kp-publish",
        "kp-publish [options]",
        "Publish helper for GRC-shaped outputs. See --help.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-validate": Command(
        "kp-validate",
        "kp-validate TARGET [--model PROVIDER]",
        "Stage 4 correlation helper for a single target.",
        (Flag("-h"), Flag("--help"), Flag("--model", value=True)),
        target_rule="Single authorized host, same discipline as recon.",
    ),
    "kp-validate-phased": Command(
        "kp-validate-phased",
        "kp-validate-phased TARGET [--provider ladder|PROFILE]",
        "Phased validation of the open ports of a recon, one question set per finding through the harness (recon output is untrusted data).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--provider", value=True),
            Flag("--model", value=True),
            Flag("--pass-id", value=True),
            Flag("--allow-external-tier"),
        ),
    ),
    "kp-template-scan": Command(
        "kp-template-scan",
        "kp-template-scan TARGET [options]",
        "Sibling nuclei-class scanner (not a fourth tool inside kp-vuln-scan).",
        (Flag("-h"), Flag("--help")),
        target_rule="Authorized scan target as implemented by the Go wrapper; not a URL list.",
    ),
    "kp-license-check": Command(
        "kp-license-check",
        "kp-license-check [JWT-or-flags]",
        "Verify a grant JWT against the embedded Ed25519+ML-DSA trust anchor. ML-DSA is mandatory.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-receipt-validate": Command(
        "kp-receipt-validate",
        "kp-receipt-validate <file|->",
        "Validate a code-security run receipt JSON file (schema v1) and print a one-line summary.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-release-verify": Command(
        "kp-release-verify",
        "kp-release-verify --install-dir DIR --provenance FILE",
        "Offline install-time verification of release artifact digests against local provenance JSON (no network).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--install-dir", value=True, complete_file=True),
            Flag("--provenance", value=True, complete_file=True),
        ),
    ),
    "kp-inventory": Command(
        "kp-inventory",
        "kp-inventory <repo-root>",
        "Read-only repo inventory for code-security (languages, manifests, lockfiles, boundaries). Not network kp-recon.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-baseline": Command(
        "kp-baseline",
        "kp-baseline validate <file> | classify ... | freeze ...",
        "Validate, classify, or freeze code-security baseline and suppression JSON in the target repo (.kp/code-security/). Not phased CompareBaselineReport.",
        (Flag("-h"), Flag("--help")),
    ),
    "kp-config-guard": Command(
        "kp-config-guard",
        "kp-config-guard --diff-json <file> --out <file>",
        "Trust-model-B detector: scanner config / silencing file changes and suppression markers on added diff lines (#271).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--diff-json"),
            Flag("--out", complete_file=True),
        ),
    ),
    "kp-code-security": Command(
        "kp-code-security",
        "kp-code-security run --root R --out DIR [--base REF] | report --receipt F [--out DIR]",
        "Pre-PR code-security: inventory, scanner adapters, run receipt, Markdown report, and SARIF 2.1.0. Policy file .kp/code-security/policy.json (advisory default).",
        (
            Flag("-h"),
            Flag("--help"),
            Flag("--root"),
            Flag("--out", complete_file=True),
            Flag("--base"),
            Flag("--receipt", complete_file=True),
            Flag("--include-ignored"),
        ),
    ),
}


def assert_catalog_complete() -> None:
    missing = [n for n in PYPROJECT_SCRIPTS if n not in COMMANDS]
    extra = [n for n in COMMANDS if n not in PYPROJECT_SCRIPTS]
    if missing or extra:
        raise SystemExit(f"kp_cli_surface drift missing={missing} extra={extra}")
