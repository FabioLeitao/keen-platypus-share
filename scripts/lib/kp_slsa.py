#!/usr/bin/env python3
"""Bind in-toto/SLSA subjects to on-disk files. Does not mint Sigstore signatures."""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import sys
from pathlib import Path

FORBIDDEN = ("sample_value", "BEGIN PRIVATE", "/home/", "C:\\Users\\", "/Users/")

JSON_SUBJECTS = {
    "sbom-application.cdx.json": "sbom/sbom-application.cdx.json",
    "sbom-runtime.cdx.json": "sbom/sbom-runtime.cdx.json",
    "local-provenance.json": "provenance/local-provenance.json",
}
# Attested subjects plus these files are the GitHub Release attachment set (issue #198).
RELEASE_SIDECARS = (
    "provenance/release-subjects.json",
    "provenance/attest-subject-paths.txt",
    "provenance/kp.intoto.jsonl",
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


def bundle_path(root: Path) -> Path:
    env = os.environ.get("KP_SLSA_BUNDLE")
    if env:
        return Path(env)
    return root / "provenance" / "kp.intoto.jsonl"


def _clean(raw: str, label: str) -> None:
    for needle in FORBIDDEN:
        if needle in raw:
            raise SystemExit(f"slsa {label}: forbidden substring {needle!r}")


def expected_native_rels(root: Path) -> list[str]:
    rels = list(GO_BINS) + list(FPC_BINS)
    for crate in RUST_CRATES:
        path = rust_binary_path(root, crate)
        if path.is_file():
            rels.append(path.relative_to(root).as_posix())
        else:
            rels.append(f"rust/{crate}/target/release/{crate}")
    return rels


def subject_map(root: Path, *, require_binaries: bool) -> dict[str, str]:
    out = dict(JSON_SUBJECTS)
    for rel in expected_native_rels(root):
        path = root / rel
        if path.is_file():
            base = Path(rel).name
            if base in out and out[base] != rel:
                raise SystemExit(f"slsa: duplicate subject basename {base}")
            out[base] = rel
        elif require_binaries:
            raise SystemExit(f"slsa: required native artifact missing: {rel}")
    return out


def _load_statement(obj: dict) -> dict:
    if obj.get("payload") and obj.get("payloadType"):
        raw = base64.b64decode(obj["payload"])
        stmt = json.loads(raw)
        stmt["_dsse"] = True
        stmt["_signatures"] = obj.get("signatures") or []
        return stmt
    if obj.get("_type") or obj.get("subject") is not None:
        cloned = dict(obj)
        cloned["_dsse"] = False
        cloned["_signatures"] = obj.get("signatures") or []
        return cloned
    raise SystemExit("slsa: bundle line is neither DSSE envelope nor in-toto statement")


def parse_bundle(path: Path) -> list[dict]:
    text = path.read_text(encoding="utf-8")
    _clean(text, "bundle")
    statements: list[dict] = []
    for i, line in enumerate(text.splitlines(), 1):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except json.JSONDecodeError as exc:
            raise SystemExit(f"slsa: invalid JSON on bundle line {i}: {exc}") from exc
        statements.append(_load_statement(obj))
    if not statements:
        raise SystemExit("slsa: empty bundle")
    return statements


def file_digests(root: Path, mapping: dict[str, str]) -> dict[str, str]:
    out: dict[str, str] = {}
    for base, rel in mapping.items():
        path = root / rel
        if path.is_file():
            out[base] = sha256_file(path)
    return out


def verify_statements(
    root: Path,
    statements: list[dict],
    *,
    require_all_subjects: bool,
    require_signature: bool,
    require_binaries: bool,
) -> None:
    mapping = subject_map(root, require_binaries=require_binaries)
    on_disk = file_digests(root, mapping)
    if require_all_subjects:
        missing_files = [rel for rel in mapping.values() if not (root / rel).is_file()]
        if missing_files:
            raise SystemExit(
                "slsa: required subject files missing: " + ", ".join(missing_files)
            )
    seen: set[str] = set()
    for stmt in statements:
        pred = str(stmt.get("predicateType") or "")
        type_s = str(stmt.get("_type") or "")
        if "slsa.dev" not in pred and "in-toto.io" not in type_s:
            raise SystemExit(
                "slsa: statement is not SLSA/in-toto provenance "
                f"(predicateType={pred!r})"
            )
        if require_signature:
            if not stmt.get("_dsse"):
                raise SystemExit("slsa: --require-signature needs a DSSE envelope")
            if not (stmt.get("_signatures") or []):
                raise SystemExit("slsa: DSSE signatures empty")
        subjects = stmt.get("subject") or []
        if not isinstance(subjects, list) or not subjects:
            raise SystemExit("slsa: statement has no subjects")
        for sub in subjects:
            name = Path(str(sub.get("name") or "")).name
            digest = (sub.get("digest") or {}).get("sha256")
            if not name or not digest:
                raise SystemExit("slsa: subject missing name or digest.sha256")
            if name not in mapping:
                continue
            seen.add(name)
            rel = mapping[name]
            path = root / rel
            if not path.is_file():
                raise SystemExit(f"slsa: subject {name} has no file at {rel}")
            actual = on_disk.get(name)
            if actual != str(digest).lower():
                raise SystemExit(f"slsa: digest mismatch for {name}")
    if require_all_subjects:
        missing = [n for n in mapping if n not in seen]
        if missing:
            raise SystemExit(
                "slsa: bundle missing subjects: " + ", ".join(sorted(missing))
            )


def write_subjects(root: Path, *, require_binaries: bool) -> Path:
    mapping = subject_map(root, require_binaries=require_binaries)
    out_dir = root / "provenance"
    out_dir.mkdir(parents=True, exist_ok=True)
    payload: dict = {"schema": "keen-platypus.release-subjects.v1", "files": {}}
    for base, rel in mapping.items():
        path = root / rel
        if not path.is_file():
            raise SystemExit(f"slsa: cannot write subjects; missing {rel}")
        payload["files"][rel] = {"basename": base, "sha256": sha256_file(path)}
    raw = json.dumps(payload, indent=2, sort_keys=True) + "\n"
    _clean(raw, "subjects")
    dest = out_dir / "release-subjects.json"
    dest.write_text(raw, encoding="utf-8")
    lines = "\n".join(mapping.values()) + "\n"
    (out_dir / "attest-subject-paths.txt").write_text(lines, encoding="utf-8")
    return dest


def list_subjects(*, require_binaries: bool) -> int:
    root = repo_root()
    mapping = subject_map(root, require_binaries=require_binaries)
    for rel in mapping.values():
        print(rel)
    return 0


def release_upload_paths(*, require_binaries: bool) -> int:
    """Print relative paths that must be attached to a GitHub Release (issue #198)."""
    root = repo_root()
    mapping = subject_map(root, require_binaries=require_binaries)
    rels: list[str] = list(mapping.values())
    for extra in RELEASE_SIDECARS:
        if extra not in rels:
            rels.append(extra)
    missing = [rel for rel in rels if not (root / rel).is_file()]
    if missing:
        raise SystemExit("slsa: release upload missing files: " + ", ".join(missing))
    for rel in rels:
        print(rel)
    return 0


def verify_cmd(
    *, require: bool, require_signature: bool, require_binaries: bool
) -> int:
    root = repo_root()
    path = bundle_path(root)
    if not path.is_file():
        if require:
            raise SystemExit(
                "slsa: missing bundle — set KP_SLSA_BUNDLE or provenance/kp.intoto.jsonl"
            )
        print(
            "verify-slsa: no bundle (dev); local provenance is not SLSA",
            file=sys.stderr,
        )
        return 0
    statements = parse_bundle(path)
    verify_statements(
        root,
        statements,
        require_all_subjects=require,
        require_signature=require_signature,
        require_binaries=require_binaries,
    )
    print("verify-slsa: subject digests match on-disk files", file=sys.stderr)
    return 0


def main() -> int:
    p = argparse.ArgumentParser(
        description="KP SLSA/in-toto subject binding (no key minting)"
    )
    p.add_argument(
        "mode",
        choices=("verify", "write-subjects", "list-subjects", "release-upload-paths"),
    )
    p.add_argument(
        "--require",
        action="store_true",
        help="Fail if bundle or any mapped subject file/digest is missing",
    )
    p.add_argument(
        "--require-signature",
        action="store_true",
        help="Fail unless DSSE signatures are present (release path)",
    )
    p.add_argument(
        "--require-binaries",
        action="store_true",
        help="Fail unless every GO/Rust/FPC native path from the SBOM inventory exists",
    )
    args = p.parse_args()
    root = repo_root()
    if args.mode == "write-subjects":
        dest = write_subjects(root, require_binaries=args.require_binaries)
        print(f"write-subjects: {dest}", file=sys.stderr)
        return 0
    if args.mode == "list-subjects":
        return list_subjects(require_binaries=args.require_binaries)
    if args.mode == "release-upload-paths":
        return release_upload_paths(require_binaries=args.require_binaries)
    return verify_cmd(
        require=args.require,
        require_signature=args.require_signature,
        require_binaries=args.require_binaries,
    )


if __name__ == "__main__":
    raise SystemExit(main())
