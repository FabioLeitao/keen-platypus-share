#!/usr/bin/env python3
"""Deterministic CycloneDX 1.5 dual BOM for keen-platypus (stdlib only)."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess  # nosec B404 — invokes pinned go/cargo tooling with fixed argv
import sys
from pathlib import Path

APP_SERIAL = "urn:uuid:b8d5f129-7c3e-4a22-9d4b-000000001960"
RT_SERIAL = "urn:uuid:b8d5f129-7c3e-4a22-9d4b-000000001961"
STAMP = "2026-09-20T00:00:00Z"
FORBIDDEN = ("sample_value", "BEGIN PRIVATE", "/home/", "C:\\Users\\", "/Users/")

GO_FIRST_PARTY_PREFIX = "github.com/DataBoar/keen-platypus/"

# Native artifact roles from scripts/build-native-bins.sh (path relative to repo).
GO_BINS = (
    "go/kp-recon/kp-recon",
    "go/kp-layer-c/kp-layer-c",
    "go/kp-redact/kp-redact",
    "go/kp-issue-prep/kp-issue-prep",
    "go/kp-diff-prep/kp-diff-prep",
    "go/kp-base-receipt/kp-base-receipt",
    "go/kp-acp/kp-acp",
    "go/kp-cred-check/kp-cred-check",
    "go/kp-receipt-validate/kp-receipt-validate",
    "go/kp-release-verify/kp-release-verify",
    "go/kp-inventory/kp-inventory",
    "go/kp-baseline/kp-baseline",
    "go/kpconfigguard/kp-config-guard",
    "go/kp-code-security/kp-code-security",
    "go/kp-publish/kp-publish",
    "go/kp-vuln-scan/kp-vuln-scan",
    "go/kp-template-scan/kp-template-scan",
    "go/kp-cve-lookup/kp-cve-lookup",
    "go/kp-stage4/kp-stage4",
    "go/kp-license-check/kp-license-check",
)
RUST_CRATES = ("kp-notify-webhook", "kp-notify-signal", "kp-otel")
FPC_BINS = (
    "fpc/kp-harness-setup/kp_harness_setup",
    "fpc/kp-health/kp_health",
    "fpc/kp-doctor/kp_doctor",
    "fpc/kp-status/kp_status",
    "fpc/zero-review/zero_review",
    "fpc/kp-layer-a/kp_layer_a",
    "fpc/kp-stage45/kp_stage45",
    "fpc/kp-passive-recon/kp_passive_recon",
    "fpc/kp-deep-test/kp_deep_test",
    "fpc/kp-sage-triage/kp_sage_triage",
    "fpc/kp-lynx-query/kp_lynx_query",
    "fpc/kp-review/kp_review",
    "fpc/kp-review-phased/kp_review_phased",
    "fpc/kp-review-clj-tier0/kp_review_clj_tier0",
    "fpc/kp-recon-export/kp_recon_export",
    "fpc/kp-recon-export-audience/kp_recon_export_audience",
    "fpc/kp-code-review/kp_code_review",
    "fpc/kp-code-review-pr-comment/kp_code_review_pr_comment",
    "fpc/kp-validate/kp_validate",
)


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


def product_version(root: Path) -> str:
    text = (root / "pywrap" / "pyproject.toml").read_text(encoding="utf-8")
    m = re.search(r'(?m)^version\s*=\s*"([^"]+)"', text)
    return m.group(1) if m else "unknown"


def _license_arr(name: str, url: str | None = None) -> list[dict]:
    lic: dict = {"license": {"name": name}}
    if url:
        lic["license"]["url"] = url
    return [lic]


def parse_go_mod_requires(gomod: Path) -> list[tuple[str, str]]:
    """Direct requires from go.mod — used only to fail-closed if go list drops one."""
    lines = gomod.read_text(encoding="utf-8").splitlines()
    out: list[tuple[str, str]] = []
    in_block = False
    for raw in lines:
        line = raw.split("//", 1)[0].strip()
        if not line:
            continue
        if line.startswith("require ("):
            in_block = True
            continue
        if in_block:
            if line == ")":
                in_block = False
                continue
            parts = line.split()
            if len(parts) >= 2:
                out.append((parts[0], parts[1]))
            continue
        if line.startswith("require "):
            parts = line.split()
            if len(parts) >= 3:
                out.append((parts[1], parts[2]))
    return out


def _go_env() -> dict[str, str]:
    env = os.environ.copy()
    env.pop("GOFLAGS", None)
    return env


def _decode_json_stream(text: str) -> list[dict]:
    if not text.strip():
        return []
    dec = json.JSONDecoder()
    idx = 0
    objs: list[dict] = []
    while idx < len(text):
        while idx < len(text) and text[idx].isspace():
            idx += 1
        if idx >= len(text):
            break
        obj, end = dec.raw_decode(text[idx:])
        objs.append(obj)
        idx += end
    return objs


def go_modules_for_dir(mod_dir: Path) -> list[dict]:
    """Resolved module graph via `go list`. Fail closed; do not fall back to go.mod-only."""
    if shutil.which("go") is None:
        raise SystemExit("sbom: go toolchain required (go list)")
    gomod = mod_dir / "go.mod"
    requires = parse_go_mod_requires(gomod)
    # Vendor trees cannot compute `go list -m all`. Query each required module instead.
    if (mod_dir / "vendor").is_dir():
        paths = [p for p, _ in requires]
        if not paths:
            cmd = ["go", "list", "-mod=vendor", "-m", "-json"]
        else:
            cmd = ["go", "list", "-mod=vendor", "-m", "-json", *paths]
    else:
        cmd = ["go", "list", "-mod=mod", "-m", "-json", "all"]
    proc = subprocess.run(  # nosec B603 — go list argv built from module paths only
        cmd,
        cwd=mod_dir,
        env=_go_env(),
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        err = (proc.stderr or proc.stdout or "").strip()
        raise SystemExit(f"sbom: go list failed in {mod_dir}: {err}")
    return _decode_json_stream(proc.stdout)


def collect_go_third_party(root: Path) -> list[tuple[str, str]]:
    seen: dict[tuple[str, str], None] = {}
    for gomod in sorted(root.glob("go/*/go.mod")):
        listed = {
            (m.get("Path") or "", m.get("Version") or "unknown")
            for m in go_modules_for_dir(gomod.parent)
        }
        for path, ver in parse_go_mod_requires(gomod):
            if not path or path.startswith(GO_FIRST_PARTY_PREFIX):
                continue
            if not any(p == path for p, _ in listed):
                raise SystemExit(
                    f"sbom: go.mod require {path} missing from go list in {gomod.parent.name}"
                )
        for path, ver in listed:
            if not path or path.startswith(GO_FIRST_PARTY_PREFIX):
                continue
            seen[(path, ver)] = None
    return sorted(seen)


def parse_cargo_lock(lock_path: Path) -> list[tuple[str, str]]:
    if not lock_path.is_file():
        return []
    packages: list[tuple[str, str]] = []
    name = version = None
    in_pkg = False
    for line in lock_path.read_text(encoding="utf-8").splitlines():
        if line.strip() == "[[package]]":
            if in_pkg and name and version:
                packages.append((name, version))
            name = version = None
            in_pkg = True
            continue
        if in_pkg and line.startswith("name = "):
            name = line.split("=", 1)[1].strip().strip('"')
        elif in_pkg and line.startswith("version = "):
            version = line.split("=", 1)[1].strip().strip('"')
        elif in_pkg and line.startswith("[") and not line.startswith("[["):
            if name and version:
                packages.append((name, version))
            name = version = None
            in_pkg = False
    if in_pkg and name and version:
        packages.append((name, version))
    return packages


def collect_rust_third_party(root: Path) -> list[tuple[str, str]]:
    first_party = set(RUST_CRATES)
    seen: dict[tuple[str, str], None] = {}
    for crate in RUST_CRATES:
        lock = root / "rust" / crate / "Cargo.lock"
        if not lock.is_file():
            raise SystemExit(f"sbom: missing Cargo.lock for rust/{crate}")
        for name, ver in parse_cargo_lock(lock):
            if name in first_party:
                continue
            seen[(name, ver)] = None
    return sorted(seen)


def rust_binary_path(root: Path, crate: str) -> Path:
    musl = (
        root
        / "rust"
        / crate
        / "target"
        / "x86_64-unknown-linux-musl"
        / "release"
        / crate
    )
    native = root / "rust" / crate / "target" / "release" / crate
    if musl.is_file():
        return musl
    return native


def application_bom(root: Path) -> dict:
    go_third = collect_go_third_party(root)
    rust_third = collect_rust_third_party(root)
    version = product_version(root)
    components: list[dict] = [
        {
            "type": "library",
            "bom-ref": "pkg:pypi/hatchling",
            "name": "hatchling",
            "purl": "pkg:pypi/hatchling",
            "description": "Python build-system require (pywrap/pyproject.toml). No runtime deps.",
        }
    ]
    for path, ver in go_third:
        components.append(
            {
                "type": "library",
                "bom-ref": f"pkg:golang/{path}@{ver}",
                "name": path,
                "version": ver,
                "purl": f"pkg:golang/{path}@{ver}",
            }
        )
    for name, ver in rust_third:
        components.append(
            {
                "type": "library",
                "bom-ref": f"pkg:cargo/{name}@{ver}",
                "name": name,
                "version": ver,
                "purl": f"pkg:cargo/{name}@{ver}",
            }
        )
    return {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "serialNumber": APP_SERIAL,
        "version": 1,
        "metadata": {
            "timestamp": STAMP,
            "tools": [{"vendor": "DataBoar", "name": "kp-sbom-cdx", "version": "1"}],
            "component": {
                "type": "application",
                "bom-ref": f"pkg:generic/keen-platypus@{version}",
                "name": "keen-platypus",
                "version": version,
                "description": (
                    "Polyglot sidecar (Go/Rust/FPC + Python dispatch). License proprietary "
                    "(root LICENSE / pywrap license text), not an OSI SPDX id."
                ),
                "licenses": _license_arr("proprietary"),
            },
            "properties": [
                {"name": "kp:go-third-party-modules", "value": str(len(go_third))},
                {"name": "kp:rust-third-party-packages", "value": str(len(rust_third))},
                {"name": "kp:fpc-crates", "value": "not-applicable"},
                {"name": "kp:python-runtime-deps", "value": "none"},
                {"name": "kp:image", "value": "none"},
                {"name": "kp:stdlib-itemized", "value": "false"},
            ],
        },
        "components": components,
    }


def runtime_components(root: Path, *, include_hashes: bool) -> list[dict]:
    out: list[dict] = []
    for rel in GO_BINS:
        path = root / rel
        present = path.is_file()
        comp: dict = {
            "type": "application",
            "bom-ref": f"file:{rel}",
            "name": Path(rel).name,
            "description": "Go native binary (build-native-bins.sh).",
        }
        if include_hashes and present:
            comp["hashes"] = [{"alg": "SHA-256", "content": sha256_file(path)}]
        out.append(comp)
    for crate in RUST_CRATES:
        path = rust_binary_path(root, crate)
        rel = (
            path.relative_to(root).as_posix()
            if path.is_file()
            else f"rust/{crate}/target/release/{crate}"
        )
        comp = {
            "type": "application",
            "bom-ref": f"file:rust/{crate}",
            "name": crate,
            "description": "Rust native binary (build-native-bins.sh).",
        }
        if include_hashes and path.is_file():
            comp["hashes"] = [{"alg": "SHA-256", "content": sha256_file(path)}]
            comp["properties"] = [{"name": "kp:path-role", "value": rel}]
        out.append(comp)
    for rel in FPC_BINS:
        path = root / rel
        comp = {
            "type": "application",
            "bom-ref": f"file:{rel}",
            "name": Path(rel).name,
            "description": "FPC native binary (build-native-bins.sh).",
        }
        if include_hashes and path.is_file():
            comp["hashes"] = [{"alg": "SHA-256", "content": sha256_file(path)}]
        out.append(comp)
    out.append(
        {
            "type": "application",
            "bom-ref": "pkg:pypi/keen-platypus",
            "name": "keen-platypus",
            "description": "Python/pipx dispatcher (pywrap). Not a container image.",
        }
    )
    return out


def runtime_bom(root: Path, *, include_hashes: bool) -> dict:
    version = product_version(root)
    present_n = 0
    for rel in GO_BINS + FPC_BINS:
        if (root / rel).is_file():
            present_n += 1
    for crate in RUST_CRATES:
        if rust_binary_path(root, crate).is_file():
            present_n += 1
    return {
        "bomFormat": "CycloneDX",
        "specVersion": "1.5",
        "serialNumber": RT_SERIAL,
        "version": 1,
        "metadata": {
            "timestamp": STAMP,
            "tools": [{"vendor": "DataBoar", "name": "kp-sbom-cdx", "version": "1"}],
            "component": {
                "type": "application",
                "bom-ref": f"pkg:generic/keen-platypus@{version}#runtime",
                "name": "keen-platypus-runtime",
                "version": version,
                "description": (
                    "Distributable native executable set + pipx shim. No container image "
                    "in this repository — image SBOM is not applicable."
                ),
                "licenses": _license_arr("proprietary"),
            },
            "properties": [
                {"name": "kp:packaging", "value": "polyglot-native-plus-pipx"},
                {"name": "kp:image", "value": "none"},
                {
                    "name": "kp:native-binaries-present",
                    "value": "checked-in" if not include_hashes else str(present_n),
                },
            ],
        },
        "components": runtime_components(root, include_hashes=include_hashes),
    }


def dumps(obj: dict) -> str:
    return json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=True) + "\n"


def assert_clean(text: str, label: str) -> None:
    for needle in FORBIDDEN:
        if needle in text:
            raise SystemExit(f"sbom {label}: forbidden substring {needle!r}")


def strip_runtime_volatile(obj: dict) -> dict:
    out = json.loads(json.dumps(obj))
    for p in out.get("metadata", {}).get("properties", []):
        if p.get("name") == "kp:native-binaries-present":
            p["value"] = "checked-in"
    for c in out.get("components", []):
        c.pop("hashes", None)
        props = c.get("properties") or []
        c["properties"] = [x for x in props if x.get("name") != "kp:path-role"]
        if not c["properties"]:
            c.pop("properties", None)
    return out


def write_pair(root: Path) -> None:
    app = dumps(application_bom(root))
    rt_live = runtime_bom(root, include_hashes=True)
    assert_clean(app, "application")
    assert_clean(dumps(rt_live), "runtime")
    sbom = root / "sbom"
    sbom.mkdir(exist_ok=True)
    (sbom / "sbom-application.cdx.json").write_text(app, encoding="utf-8")
    committed_rt = strip_runtime_volatile(rt_live)
    (sbom / "sbom-runtime.cdx.json").write_text(dumps(committed_rt), encoding="utf-8")


def check_pair(root: Path) -> None:
    app_path = root / "sbom" / "sbom-application.cdx.json"
    rt_path = root / "sbom" / "sbom-runtime.cdx.json"
    if not app_path.is_file() or not rt_path.is_file():
        raise SystemExit(
            "check-sbom: missing sbom/sbom-application.cdx.json or sbom-runtime.cdx.json"
        )
    want_app = dumps(application_bom(root))
    got_app = app_path.read_text(encoding="utf-8")
    assert_clean(got_app, "application")
    if got_app != want_app:
        raise SystemExit(
            "check-sbom: sbom-application.cdx.json stale — run scripts/generate-sbom.sh"
        )
    want_rt = dumps(strip_runtime_volatile(runtime_bom(root, include_hashes=True)))
    got_rt = rt_path.read_text(encoding="utf-8")
    assert_clean(got_rt, "runtime")
    if json.loads(got_rt) != json.loads(want_rt):
        raise SystemExit(
            "check-sbom: sbom-runtime.cdx.json stale — run scripts/generate-sbom.sh"
        )
    live = runtime_bom(root, include_hashes=True)
    by_ref = {c.get("bom-ref"): c for c in live.get("components", [])}
    for rel in GO_BINS + FPC_BINS:
        path = root / rel
        if not path.is_file():
            continue
        hashes = (by_ref.get(f"file:{rel}") or {}).get("hashes")
        if not hashes:
            raise SystemExit(f"check-sbom: {rel} present but runtime hash missing")
        if hashes[0]["content"] != sha256_file(path):
            raise SystemExit(f"check-sbom: runtime SHA-256 does not match {rel}")
    for crate in RUST_CRATES:
        path = rust_binary_path(root, crate)
        if not path.is_file():
            continue
        hashes = (by_ref.get(f"file:rust/{crate}") or {}).get("hashes")
        if not hashes:
            raise SystemExit(
                f"check-sbom: rust {crate} present but runtime hash missing"
            )
        if hashes[0]["content"] != sha256_file(path):
            raise SystemExit(f"check-sbom: runtime SHA-256 does not match rust/{crate}")
    names = {c.get("name") for c in json.loads(got_app).get("components", [])}
    for gomod in sorted(root.glob("go/*/go.mod")):
        for path, _ver in parse_go_mod_requires(gomod):
            if not path or path.startswith(GO_FIRST_PARTY_PREFIX):
                continue
            if path not in names:
                raise SystemExit(
                    f"check-sbom: go.mod require {path} missing from application SBOM"
                )
    reject_spdx_sidecars(root)
    print("check-sbom: dual CycloneDX OK", file=sys.stderr)


def spdx_sidecar_paths(root: Path) -> list[str]:
    """Committed SPDX files under sbom/ would be a second inventory (issue #197)."""
    sbom = root / "sbom"
    if not sbom.is_dir():
        return []
    hits: list[str] = []
    for path in sbom.iterdir():
        if not path.is_file():
            continue
        name = path.name.lower()
        if "spdx" in name:
            hits.append(path.relative_to(root).as_posix())
    return sorted(hits)


def reject_spdx_sidecars(root: Path) -> None:
    hits = spdx_sidecar_paths(root)
    if hits:
        raise SystemExit(
            "check-sbom: SPDX sidecar files are not allowed (canonical CycloneDX only): "
            + ", ".join(hits)
        )


def main() -> int:
    p = argparse.ArgumentParser(
        description="Keen Platypus dual CycloneDX (no Syft, no GHAS)"
    )
    p.add_argument("--write", action="store_true")
    p.add_argument("--check", action="store_true")
    args = p.parse_args()
    root = repo_root()
    if args.write:
        write_pair(root)
        return 0
    if args.check:
        check_pair(root)
        return 0
    p.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
