#!/usr/bin/env python3
"""Local provenance emit/verify. Not a Sigstore/SLSA attestation."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import re
import subprocess  # nosec B404 — provenance helpers invoke git/tooling with fixed argv
import sys
from pathlib import Path

SCHEMA = "keen-platypus.local-provenance.v1"
FORBIDDEN = ("sample_value", "BEGIN PRIVATE", "/home/", "C:\\Users\\", "/Users/")
# GitHub Actions metadata only — never tokens. Issue #196 “workflow inputs”.
WORKFLOW_ENV_KEYS = (
    "GITHUB_EVENT_NAME",
    "GITHUB_REF",
    "GITHUB_SHA",
    "GITHUB_RUN_ID",
    "GITHUB_WORKFLOW",
    "GITHUB_JOB",
)

sys.path.insert(0, str(Path(__file__).resolve().parent))
from kp_sbom_cdx import FPC_BINS, GO_BINS, RUST_CRATES, rust_binary_path  # noqa: E402


def repo_root() -> Path:
    env = os.environ.get("KP_ROOT")
    if env:
        return Path(env).resolve()
    return Path(__file__).resolve().parent.parent.parent


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def git_head(root: Path) -> str:
    p = subprocess.run(
        ["git", "rev-parse", "HEAD"],
        cwd=root,
        check=True,
        capture_output=True,
        text=True,
    )  # nosec B603 B607
    return p.stdout.strip()


def product_version(root: Path) -> str:
    env = os.environ.get("KP_VERSION")
    if env:
        return env
    text = (root / "pywrap" / "pyproject.toml").read_text(encoding="utf-8")
    m = re.search(r'(?m)^version\s*=\s*"([^"]+)"', text)
    return m.group(1) if m else "unknown"


def _tool(cmd: list[str]) -> str | None:
    try:
        p = subprocess.run(  # nosec B603 — cmd built from fixed tool names in callers
            cmd, check=True, capture_output=True, text=True
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    return p.stdout.strip().splitlines()[0] if p.stdout.strip() else None


def out_path(root: Path) -> Path:
    env = os.environ.get("KP_PROVENANCE_OUT")
    if env:
        return Path(env)
    cache = root / "scripts" / ".cache"
    cache.mkdir(parents=True, exist_ok=True)
    return cache / "provenance.json"


def workflow_inputs(commit: str) -> dict:
    github: dict[str, str] = {}
    for key in WORKFLOW_ENV_KEYS:
        val = os.environ.get(key, "").strip()
        if val:
            github[key] = val
    sha = github.get("GITHUB_SHA")
    if sha and sha.lower() != commit.lower():
        raise SystemExit(
            "provenance: GITHUB_SHA does not match git HEAD — refuse mismatched workflow input"
        )
    return {"recorded": bool(github), "github": github}


def document() -> dict:
    root = repo_root()
    commit = git_head(root)
    app = root / "sbom" / "sbom-application.cdx.json"
    rt = root / "sbom" / "sbom-runtime.cdx.json"
    if not app.is_file() or not rt.is_file():
        raise SystemExit("provenance: dual SBOM files missing — generate-sbom first")
    artifacts: list[dict] = []
    for rel in GO_BINS + FPC_BINS:
        path = root / rel
        if path.is_file():
            artifacts.append(
                {
                    "path_role": rel,
                    "present": True,
                    "sha256": sha256_file(path),
                }
            )
    for crate in RUST_CRATES:
        path = rust_binary_path(root, crate)
        if path.is_file():
            artifacts.append(
                {
                    "path_role": f"rust/{crate}",
                    "present": True,
                    "sha256": sha256_file(path),
                }
            )
    slsa_path = root / "provenance" / "kp.intoto.jsonl"
    legacy_path = root / "provenance" / "in-toto.jsonl"
    if slsa_path.is_file():
        attestation = {
            "status": "present",
            "kind": "slsa-dsse",
            "reason": (
                "Found provenance/kp.intoto.jsonl. This local JSON is still not the "
                "signed bundle; verify subjects with verify-slsa.sh and signatures "
                "with gh attestation verify on a GitHub-issued bundle."
            ),
        }
    elif legacy_path.is_file():
        attestation = {
            "status": "present",
            "kind": "in-toto-jsonl",
            "reason": "Found provenance/in-toto.jsonl; verify with the issuing tool.",
        }
    else:
        attestation = {
            "status": "missing",
            "kind": "none",
            "reason": (
                "No Sigstore/SLSA/in-toto bundle in this repository. "
                "This JSON is local evidence only — not a signed attestation."
            ),
        }
    toolchain = {
        "python": sys.version.split()[0],
        "os": platform.system().lower(),
        "arch": platform.machine(),
    }
    go_v = _tool(["go", "env", "GOVERSION"])
    if go_v:
        toolchain["go"] = go_v
    rustc = _tool(["rustc", "--version"])
    if rustc:
        toolchain["rustc"] = rustc
    fpc = _tool(["fpc", "-iV"])
    if fpc:
        toolchain["fpc"] = fpc
    doc = {
        "schema": SCHEMA,
        "source_commit": commit,
        "version": product_version(root),
        "toolchain": toolchain,
        "workflow_inputs": workflow_inputs(commit),
        "artifacts": artifacts,
        "sbom": {
            "application": {
                "path": "sbom/sbom-application.cdx.json",
                "sha256": sha256_file(app),
            },
            "runtime": {
                "path": "sbom/sbom-runtime.cdx.json",
                "sha256": sha256_file(rt),
            },
        },
        "attestation": attestation,
        "signed_slsa": False,
        "privacy": "metadata-only; no L1 values; no filesystem home paths",
    }
    raw = json.dumps(doc, indent=2, sort_keys=True)
    for needle in FORBIDDEN:
        if needle in raw:
            raise SystemExit(f"provenance: forbidden substring {needle!r}")
    return doc


def emit() -> int:
    root = repo_root()
    doc = document()
    path = out_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(doc, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    shown = (
        path.as_posix()
        if os.environ.get("KP_PROVENANCE_OUT")
        else "scripts/.cache/provenance.json"
    )
    print(f"emit-provenance: wrote {shown}", file=sys.stderr)
    return 0


def verify() -> int:
    root = repo_root()
    path = out_path(root)
    if not path.is_file():
        raise SystemExit(
            "verify-provenance: missing provenance file — run emit-provenance.sh"
        )
    got = json.loads(path.read_text(encoding="utf-8"))
    raw = json.dumps(got)
    for needle in FORBIDDEN:
        if needle in raw:
            raise SystemExit(f"verify-provenance: forbidden substring {needle!r}")
    want = document()
    if got.get("schema") != SCHEMA:
        raise SystemExit("verify-provenance: unknown schema")
    if got.get("source_commit") != want["source_commit"]:
        raise SystemExit("verify-provenance: source_commit mismatch")
    if got.get("version") != want["version"]:
        raise SystemExit("verify-provenance: version mismatch")
    if got.get("workflow_inputs") != want.get("workflow_inputs"):
        raise SystemExit("verify-provenance: workflow_inputs mismatch")
    if got["sbom"]["application"]["sha256"] != want["sbom"]["application"]["sha256"]:
        raise SystemExit("verify-provenance: application SBOM digest mismatch")
    if got["sbom"]["runtime"]["sha256"] != want["sbom"]["runtime"]["sha256"]:
        raise SystemExit("verify-provenance: runtime SBOM digest mismatch")
    want_by = {a["path_role"]: a["sha256"] for a in want["artifacts"]}
    got_by = {a["path_role"]: a.get("sha256") for a in got.get("artifacts") or []}
    for role, digest in want_by.items():
        if got_by.get(role) != digest:
            raise SystemExit(f"verify-provenance: artifact digest mismatch for {role}")
    att = got.get("attestation") or {}
    if att.get("status") == "present" and att.get("kind") not in (
        "in-toto-jsonl",
        "sigstore",
        "slsa-dsse",
    ):
        raise SystemExit("verify-provenance: invented attestation kind")
    if att.get("status") == "present":
        slsa_path = root / "provenance" / "kp.intoto.jsonl"
        legacy_path = root / "provenance" / "in-toto.jsonl"
        if att.get("kind") == "slsa-dsse":
            if not slsa_path.is_file():
                raise SystemExit(
                    "verify-provenance: slsa-dsse claimed without kp.intoto.jsonl"
                )
            from kp_slsa import parse_bundle, verify_statements

            verify_statements(
                root,
                parse_bundle(slsa_path),
                require_all_subjects=True,
                require_signature=True,
            )
        elif not legacy_path.is_file() and not slsa_path.is_file():
            raise SystemExit(
                "verify-provenance: attestation claimed present without bundle"
            )
    elif att.get("status") != "missing":
        raise SystemExit(
            "verify-provenance: attestation.status must be missing or present"
        )
    if got.get("signed_slsa") is True:
        raise SystemExit("verify-provenance: local JSON must not set signed_slsa true")
    print("verify-provenance: OK (attestation=%s)" % att.get("status"), file=sys.stderr)
    return 0


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("mode", choices=("emit", "verify"))
    args = p.parse_args()
    if args.mode == "emit":
        return emit()
    return verify()


if __name__ == "__main__":
    raise SystemExit(main())
