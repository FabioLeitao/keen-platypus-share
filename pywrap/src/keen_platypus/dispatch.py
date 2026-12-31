"""Thin platform dispatcher (ADR-0008 item 2). No mission logic."""

from __future__ import annotations

import json
import os
import platform
import re
import subprocess  # nosec B404 — ADR-0008 dispatcher; no shell, fixed tool names
import sys
from pathlib import Path

_STALE_WARN_EMITTED = False

# tool name -> repo-relative native build outputs (first existing wins)
_REPO_CANDIDATES: dict[str, tuple[str, ...]] = {
    "kp-recon": ("go/kp-recon/kp-recon", "go/kp-recon/kp-recon.exe"),
    "kp-layer-c": ("go/kp-layer-c/kp-layer-c", "go/kp-layer-c/kp-layer-c.exe"),
    "kp-redact": ("go/kp-redact/kp-redact", "go/kp-redact/kp-redact.exe"),
    "kp-notify-webhook": (
        "rust/kp-notify-webhook/target/release/kp-notify-webhook",
        "rust/kp-notify-webhook/target/release/kp-notify-webhook.exe",
        "rust/kp-notify-webhook/target/x86_64-unknown-linux-musl/release/kp-notify-webhook",
    ),
    "kp-notify-signal": (
        "rust/kp-notify-signal/target/release/kp-notify-signal",
        "rust/kp-notify-signal/target/release/kp-notify-signal.exe",
        "rust/kp-notify-signal/target/x86_64-unknown-linux-musl/release/kp-notify-signal",
    ),
    "kp-otel": (
        "rust/kp-otel/target/release/kp-otel",
        "rust/kp-otel/target/release/kp-otel.exe",
        "rust/kp-otel/target/x86_64-unknown-linux-musl/release/kp-otel",
    ),
    "kp-health": ("fpc/kp-health/kp_health", "fpc/kp-health/kp_health.exe"),
    "kp-doctor": ("fpc/kp-doctor/kp_doctor", "fpc/kp-doctor/kp_doctor.exe"),
    "kp-status": ("fpc/kp-status/kp_status", "fpc/kp-status/kp_status.exe"),
    "kp-harness-setup": (
        "fpc/kp-harness-setup/kp_harness_setup",
        "fpc/kp-harness-setup/kp_harness_setup.exe",
    ),
    "zero-review": ("fpc/zero-review/zero_review", "fpc/zero-review/zero_review.exe"),
    "kp-layer-a": ("fpc/kp-layer-a/kp_layer_a", "fpc/kp-layer-a/kp_layer_a.exe"),
    "kp-stage45": ("fpc/kp-stage45/kp_stage45", "fpc/kp-stage45/kp_stage45.exe"),
    "kp-passive-recon": (
        "fpc/kp-passive-recon/kp_passive_recon",
        "fpc/kp-passive-recon/kp_passive_recon.exe",
    ),
    "kp-deep-test": (
        "fpc/kp-deep-test/kp_deep_test",
        "fpc/kp-deep-test/kp_deep_test.exe",
    ),
    "kp-sage-triage": (
        "fpc/kp-sage-triage/kp_sage_triage",
        "fpc/kp-sage-triage/kp_sage_triage.exe",
    ),
    "kp-lynx-query": (
        "fpc/kp-lynx-query/kp_lynx_query",
        "fpc/kp-lynx-query/kp_lynx_query.exe",
    ),
    "kp-review": ("fpc/kp-review/kp_review", "fpc/kp-review/kp_review.exe"),
    "kp-review-clj-tier0": (
        "fpc/kp-review-clj-tier0/kp_review_clj_tier0",
        "fpc/kp-review-clj-tier0/kp_review_clj_tier0.exe",
    ),
    "kp-review-phased": (
        "fpc/kp-review-phased/kp_review_phased",
        "fpc/kp-review-phased/kp_review_phased.exe",
    ),
    "kp-issue-triage": (
        "fpc/kp-review-phased/kp_review_phased",
        "fpc/kp-review-phased/kp_review_phased.exe",
    ),
    "kp-cred-check": (
        "go/kp-cred-check/kp-cred-check",
        "go/kp-cred-check/kp-cred-check.exe",
    ),
    "kp-publish": (
        "go/kp-publish/kp-publish",
        "go/kp-publish/kp-publish.exe",
    ),
    "kp-validate": (
        "fpc/kp-validate/kp_validate",
        "fpc/kp-validate/kp_validate.exe",
    ),
    "kp-validate-phased": (
        "fpc/kp-review-phased/kp_review_phased",
        "fpc/kp-review-phased/kp_review_phased.exe",
    ),
    "kp-vuln-scan": (
        "go/kp-vuln-scan/kp-vuln-scan",
        "go/kp-vuln-scan/kp-vuln-scan.exe",
    ),
    "kp-template-scan": (
        "go/kp-template-scan/kp-template-scan",
        "go/kp-template-scan/kp-template-scan.exe",
    ),
    "kp-cve-lookup": (
        "go/kp-cve-lookup/kp-cve-lookup",
        "go/kp-cve-lookup/kp-cve-lookup.exe",
    ),
    "kp-stage4": (
        "go/kp-stage4/kp-stage4",
        "go/kp-stage4/kp-stage4.exe",
    ),
    "kp-license-check": (
        "go/kp-license-check/kp-license-check",
        "go/kp-license-check/kp-license-check.exe",
    ),
    "kp-receipt-validate": (
        "go/kp-receipt-validate/kp-receipt-validate",
        "go/kp-receipt-validate/kp-receipt-validate.exe",
    ),
    "kp-release-verify": (
        "go/kp-release-verify/kp-release-verify",
        "go/kp-release-verify/kp-release-verify.exe",
    ),
    "kp-inventory": (
        "go/kp-inventory/kp-inventory",
        "go/kp-inventory/kp-inventory.exe",
    ),
    "kp-baseline": (
        "go/kp-baseline/kp-baseline",
        "go/kp-baseline/kp-baseline.exe",
    ),
    "kp-config-guard": (
        "go/kpconfigguard/kp-config-guard",
        "go/kpconfigguard/kp-config-guard.exe",
    ),
    "kp-code-security": (
        "go/kp-code-security/kp-code-security",
        "go/kp-code-security/kp-code-security.exe",
    ),
    "kp-recon-export": (
        "fpc/kp-recon-export/kp_recon_export",
        "fpc/kp-recon-export/kp_recon_export.exe",
    ),
    "kp-recon-export-audience": (
        "fpc/kp-recon-export-audience/kp_recon_export_audience",
        "fpc/kp-recon-export-audience/kp_recon_export_audience.exe",
    ),
    "kp-code-review": (
        "fpc/kp-code-review/kp_code_review",
        "fpc/kp-code-review/kp_code_review.exe",
    ),
    "kp-code-review-pr-comment": (
        "fpc/kp-code-review-pr-comment/kp_code_review_pr_comment",
        "fpc/kp-code-review-pr-comment/kp_code_review_pr_comment.exe",
    ),
    "kp-tui": ("tui/kp-tui", "tui/kp-tui.exe"),
}

_OS_MAP = {
    "Linux": "linux",
    "Darwin": "darwin",
    "Windows": "windows",
    "FreeBSD": "freebsd",
    "SunOS": "solaris",
}


def repo_root_from(start: Path) -> Path | None:
    cur = start.resolve()
    for p in [cur, *cur.parents]:
        if (p / "go" / "kp-recon" / "go.mod").is_file():
            return p
    return None


def platform_tag(system: str | None = None, machine: str | None = None) -> str | None:
    sysname = system if system is not None else platform.system()
    mach = (machine if machine is not None else platform.machine()).lower()
    os_id = _OS_MAP.get(sysname)
    if os_id is None:
        return None
    if mach in ("x86_64", "amd64"):
        arch = "amd64"
    elif mach in ("aarch64", "arm64"):
        arch = "arm64"
    else:
        return None
    return f"{os_id}-{arch}"


def _candidate_in(tool: str, root: Path) -> Path | None:
    for rel in _REPO_CANDIDATES.get(tool, ()):
        p = root / rel
        if p.is_file() and (os.name == "nt" or os.access(p, os.X_OK)):
            return p
    return None


def bundled_binary(tool: str, tag: str, package_dir: Path) -> Path | None:
    # The payload is the same tree the system packages install (scripts/release/stage-tree.sh):
    # repo-relative paths, so each native tool finds its siblings, skills and rules by itself.
    return _candidate_in(tool, package_dir / "payloads" / tag)


def _read_build_stamp_v2(root: Path) -> dict | None:
    path = root / "bin" / ".kp-build-stamp"
    if not path.is_file():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError, UnicodeDecodeError):
        return None
    if not isinstance(data, dict) or "binaries" not in data:
        return None
    return data


def _normalize_binary_path_for_stamp(rel: str) -> str:
    rel = rel.removesuffix(".exe")
    return re.sub(r"/target/[^/]+/release/", "/target/release/", rel)


def _stamp_entry_for_binary(
    root: Path, binary: Path, stamp: dict, tool: str
) -> dict | None:
    try:
        rel = binary.resolve().relative_to(root.resolve()).as_posix()
    except ValueError:
        return None
    binaries = stamp.get("binaries")
    if not isinstance(binaries, list):
        return None
    rel_norm = _normalize_binary_path_for_stamp(rel)
    for entry in binaries:
        if isinstance(entry, dict) and entry.get("name") == tool:
            return entry
    for entry in binaries:
        if not isinstance(entry, dict):
            continue
        stamp_path = entry.get("path", "")
        if not isinstance(stamp_path, str):
            continue
        if (
            stamp_path == rel
            or _normalize_binary_path_for_stamp(stamp_path) == rel_norm
        ):
            return entry
    return None


def _git_head(root: Path) -> str:
    cmd = ["git", "-C", str(root), "rev-parse", "HEAD"]
    try:
        proc = subprocess.run(  # nosec B603 — fixed argv, repo checkout only
            cmd,
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return ""
    if proc.returncode != 0:
        return ""
    return proc.stdout.strip()


def _expand_source_pathspecs(sources: list[str]) -> list[str]:
    out: list[str] = []
    for src in sources:
        prefix = str(src).strip().rstrip("/")
        if not prefix:
            continue
        out.append(prefix)
        out.append(f":(exclude){prefix}/**/*_test.go")
        out.append(f":(exclude){prefix}/**/testdata/**")
        out.append(f":(exclude){prefix}/**/*.md")
    return out


def _git_commit_exists(root: Path, commit: str) -> bool:
    if not commit:
        return False
    cmd = ["git", "-C", str(root), "cat-file", "-e", f"{commit}^{{commit}}"]
    try:
        proc = subprocess.run(  # nosec B603 — fixed argv, repo checkout only
            cmd,
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return False
    return proc.returncode == 0


def _git_diff_names_since_stamp(
    root: Path, commit: str, sources: list[str]
) -> list[str]:
    if not sources or not commit:
        return []
    if not _git_commit_exists(root, commit):
        return []
    pathspecs = _expand_source_pathspecs([str(s) for s in sources])
    if not pathspecs:
        return []
    cmd = [
        "git",
        "-C",
        str(root),
        "diff",
        "--name-only",
        commit,
        "HEAD",
        "--",
        *pathspecs,
    ]
    try:
        proc = subprocess.run(  # nosec B603 — fixed argv, repo checkout only
            cmd,
            capture_output=True,
            text=True,
            timeout=2,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return []
    if proc.returncode != 0:
        return []
    return [line.strip() for line in proc.stdout.splitlines() if line.strip()]


def _maybe_warn_stale_native(tool: str, root: Path, binary: Path) -> None:
    global _STALE_WARN_EMITTED
    if _STALE_WARN_EMITTED or os.environ.get("KP_NO_STALE_WARN") == "1":
        return
    if not (root / ".git").exists():
        return
    stamp = _read_build_stamp_v2(root)
    if stamp is None:
        return
    entry = _stamp_entry_for_binary(root, binary, stamp, tool)
    if entry is None:
        return
    sources = entry.get("sources")
    if not isinstance(sources, list) or not sources:
        return
    commit = stamp.get("commit")
    if not isinstance(commit, str) or not commit:
        return
    if not _git_diff_names_since_stamp(root, commit, [str(s) for s in sources]):
        return
    head = _git_head(root) or commit
    short_stamp = commit[:7]
    short_head = head[:7]
    sys.stderr.write(
        f"kp: aviso: {tool} pode estar defasado vs o código "
        f"(carimbo {short_stamp}, HEAD {short_head}); rode scripts/build-native-bins.sh\n"
    )
    _STALE_WARN_EMITTED = True


def _abs_path_from_env(name: str) -> Path | None:
    # Mesma regra do envAbsPath do kp-striker (#456/#457): ausente ou absoluto. Relativo
    # seria resolvido pelo diretório corrente.
    value = os.environ.get(name, "").strip()
    if not value:
        return None
    path = Path(value)
    if not path.is_absolute():
        raise ValueError(f"{name} deve ser um caminho absoluto: {value!r}")
    return path


def _executable_from_env(name: str) -> Path | None:
    path = _abs_path_from_env(name)
    if path is not None and not (path.is_file() and os.access(path, os.X_OK)):
        raise ValueError(f"{name} não é um arquivo executável: {str(path)!r}")
    return path


def find_repo_binary(tool: str, root: Path) -> Path | None:
    env = _executable_from_env("KP_NATIVE_BIN")
    if env is not None:
        return env
    found = _candidate_in(tool, root)
    if found is not None:
        return found
    dist = root / "dist" / "native" / tool
    if dist.is_file():
        return dist
    return None


def resolve_binary(tool: str, *, argv0: Path | None = None) -> Path | None:
    tag = platform_tag()
    pkg = Path(__file__).resolve().parent
    if tag:
        bundled = bundled_binary(tool, tag, pkg)
        if bundled is not None:
            return bundled
    # resolve() first: system packages expose /usr/bin/kp-* as symlinks into the tree.
    start = argv0.resolve().parent if argv0 is not None else pkg
    root = repo_root_from(start)
    if root is not None:
        return find_repo_binary(tool, root)
    return None


def _resolve_repo_root_and_binary(
    tool: str, *, argv0: Path | None = None
) -> tuple[Path | None, Path | None]:
    tag = platform_tag()
    pkg = Path(__file__).resolve().parent
    if tag:
        bundled = bundled_binary(tool, tag, pkg)
        if bundled is not None:
            return None, bundled
    # resolve() first: system packages expose /usr/bin/kp-* as symlinks into the tree.
    start = argv0.resolve().parent if argv0 is not None else pkg
    root = repo_root_from(start)
    if root is None:
        return None, None
    return root, find_repo_binary(tool, root)


def _run_argv(argv: list[str], env: dict[str, str] | None = None) -> int:
    # argv is a list and shell is never enabled. Semgrep's tainted-env rule still
    # treats CLI args as injection. The suppression is its own line so a formatter
    # cannot wrap it onto the `]` the way an inline comment did (PR #354).
    # nosemgrep: python.lang.security.audit.dangerous-subprocess-use-tainted-env-args.dangerous-subprocess-use-tainted-env-args
    return subprocess.run(  # nosec B603 — argv list from validated repo binary paths
        argv, check=False, env=env
    ).returncode


def _find_kp_otel_binary(root: Path | None, pkg: Path) -> Path | None:
    # Resolução DEDICADA pro kp-otel, nunca via find_repo_binary/resolve_binary: aquelas
    # funções consultam KP_NATIVE_BIN, que é por-ferramenta (pensado pra UM dispatch por
    # processo) — reusá-las aqui faria um KP_NATIVE_BIN setado pra outra tool (ex. kp-striker)
    # ser lido como se fosse o binário do kp-otel, por acidente. kp-otel tem sua própria var
    # (KP_OTEL_BIN), separada de propósito.
    env = _executable_from_env("KP_OTEL_BIN")
    if env is not None:
        return env
    tag = platform_tag()
    if tag:
        bundled = bundled_binary("kp-otel", tag, pkg)
        if bundled is not None:
            return bundled
    return _candidate_in("kp-otel", root) if root is not None else None


# KP_RUN_NO_OTEL=1 é a ÚNICA saída (opt-OUT explícito) — nunca opt-in. Todo kp-* dispatchado
# por aqui passa por telemetria por padrão (operador, 2026-10-01: "TODOS OS Bestiais... TEM
# QUE TER instrumentação... SEMPRE FOI padrão, não virou agora"). Falha de export do kp-otel
# nunca trava o comando real (confirmado em SETUP.md §8: "export failure never fails the
# run") — só a AUSÊNCIA do binário kp-otel degrada (aviso, roda sem telemetria), nunca a
# ausência/erro do collector.
def run_binary(binary: Path, args: list[str], tool: str, root: Path | None) -> int:
    pkg = Path(__file__).resolve().parent
    no_otel = os.environ.get("KP_RUN_NO_OTEL") == "1"
    try:
        # Relativo é recusado mesmo sem telemetria, como no kp-striker (D-k).
        _abs_path_from_env("KP_OTEL_BIN")
        otel_bin = None if no_otel else _find_kp_otel_binary(root, pkg)
    except ValueError as exc:
        sys.stderr.write(f"{tool}: {exc}; nada foi executado\n")
        return 2
    if not no_otel:
        if otel_bin is not None:
            env = dict(os.environ)
            env.setdefault("OTEL_EXPORTER_OTLP_ENDPOINT", "http://127.0.0.1:4318")
            env.setdefault("KP_OTEL_SERVICE", tool)
            return _run_argv(
                [str(otel_bin), "--stage", tool, "--", str(binary), *args],
                env,
            )
        sys.stderr.write(
            f"{tool}: kp-otel não encontrado — rodando SEM telemetria "
            "(defina KP_OTEL_BIN, ou KP_RUN_NO_OTEL=1 se for de propósito)\n"
        )
    # subprocess.run on every OS so tests can observe the exit code. ADR-0008
    # allows exec *or* subprocess; Windows has no execv equivalent we can use.
    return _run_argv([str(binary), *args])


def dispatch(
    tool: str, args: list[str] | None = None, *, argv0: str | None = None
) -> int:
    if args is None:
        args = sys.argv[1:]
    origin = Path(argv0) if argv0 else Path(sys.argv[0])
    try:
        root, binary = _resolve_repo_root_and_binary(tool, argv0=origin)
    except ValueError as exc:
        sys.stderr.write(f"{tool}: {exc}; nada foi executado\n")
        return 2
    if binary is None:
        tag = platform_tag() or f"{platform.system()}/{platform.machine()}"
        sys.stderr.write(
            f"{tool}: binário nativo não encontrado para {tag}. "
            "Compile com scripts/build-native-bins.sh (checkout) ou reinstale o pacote pipx.\n"
        )
        return 1
    if root is not None:
        _maybe_warn_stale_native(tool, root, binary)
    # one binary serves two commands (PR review, issue triage): tell it which one was typed
    os.environ["KP_INVOKED_AS"] = tool
    # kp-otel nunca envolve a si mesmo (recursão sem fim) — roda direto.
    if tool == "kp-otel":
        return _run_argv([str(binary), *args])
    return run_binary(binary, args, tool, root)


def _entry(tool: str) -> None:
    raise SystemExit(dispatch(tool))


def main_kp() -> None:
    """pipx `kp` — first arg is the tool name (kp-recon, kp-health, ...)."""
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        names = ", ".join(sorted(_REPO_CANDIDATES))
        sys.stderr.write(f"uso: kp <ferramenta> [args...]\nferramentas: {names}\n")
        raise SystemExit(0 if len(sys.argv) > 1 else 2)
    tool = sys.argv[1]
    if tool == "--version":
        from keen_platypus import __version__

        print(f"keen-platypus {__version__}")
        raise SystemExit(0)
    if tool not in _REPO_CANDIDATES:
        sys.stderr.write(f"kp: ferramenta desconhecida: {tool}\n")
        raise SystemExit(2)
    raise SystemExit(dispatch(tool, sys.argv[2:]))


def main() -> None:
    main_kp()


def entry_recon() -> None:
    _entry("kp-recon")


def entry_layer_c() -> None:
    _entry("kp-layer-c")


def entry_redact() -> None:
    _entry("kp-redact")


def entry_notify_webhook() -> None:
    _entry("kp-notify-webhook")


def entry_notify_signal() -> None:
    _entry("kp-notify-signal")


def entry_otel() -> None:
    _entry("kp-otel")


def entry_health() -> None:
    _entry("kp-health")


def entry_doctor() -> None:
    _entry("kp-doctor")


def entry_status() -> None:
    _entry("kp-status")


def entry_harness_setup() -> None:
    _entry("kp-harness-setup")


def entry_zero_review() -> None:
    _entry("zero-review")


def entry_layer_a() -> None:
    _entry("kp-layer-a")


def entry_stage45() -> None:
    _entry("kp-stage45")


def entry_deep_test() -> None:
    _entry("kp-deep-test")


def entry_sage_triage() -> None:
    _entry("kp-sage-triage")


def entry_lynx_query() -> None:
    _entry("kp-lynx-query")


def entry_tui() -> None:
    _entry("kp-tui")


def entry_passive_recon() -> None:
    _entry("kp-passive-recon")


def entry_review() -> None:
    _entry("kp-review")


def entry_review_phased() -> None:
    _entry("kp-review-phased")


def entry_issue_triage() -> None:
    _entry("kp-issue-triage")


def entry_review_clj_tier0() -> None:
    _entry("kp-review-clj-tier0")


def entry_recon_export() -> None:
    _entry("kp-recon-export")


def entry_recon_export_audience() -> None:
    _entry("kp-recon-export-audience")


def entry_code_review() -> None:
    _entry("kp-code-review")


def entry_code_review_pr_comment() -> None:
    _entry("kp-code-review-pr-comment")


def entry_cred_check() -> None:
    _entry("kp-cred-check")


def entry_publish() -> None:
    _entry("kp-publish")


def entry_validate() -> None:
    _entry("kp-validate")


def entry_validate_phased() -> None:
    _entry("kp-validate-phased")


def entry_vuln_scan() -> None:
    _entry("kp-vuln-scan")


def entry_template_scan() -> None:
    _entry("kp-template-scan")


def entry_cve_lookup() -> None:
    _entry("kp-cve-lookup")


def entry_stage4() -> None:
    _entry("kp-stage4")


def entry_license_check() -> None:
    _entry("kp-license-check")


def entry_receipt_validate() -> None:
    _entry("kp-receipt-validate")


def entry_release_verify() -> None:
    _entry("kp-release-verify")


def entry_inventory() -> None:
    _entry("kp-inventory")


def entry_baseline() -> None:
    _entry("kp-baseline")


def entry_config_guard() -> None:
    _entry("kp-config-guard")


def entry_code_security() -> None:
    _entry("kp-code-security")
