from __future__ import annotations

import base64
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
LIB = REPO / "scripts" / "lib"
sys.path.insert(0, str(LIB))
from kp_sbom_cdx import FPC_BINS, GO_BINS, RUST_CRATES  # noqa: E402


def _sha(path: Path) -> str:
    h = hashlib.sha256()
    h.update(path.read_bytes())
    return h.hexdigest()


def _stage(tmp: Path, *, natives: bool = False) -> None:
    (tmp / "sbom").mkdir()
    (tmp / "provenance").mkdir()
    shutil.copy(
        REPO / "sbom/sbom-application.cdx.json", tmp / "sbom/sbom-application.cdx.json"
    )
    shutil.copy(REPO / "sbom/sbom-runtime.cdx.json", tmp / "sbom/sbom-runtime.cdx.json")
    (tmp / "provenance/local-provenance.json").write_text("{}\n", encoding="utf-8")
    if natives:
        for rel in GO_BINS + FPC_BINS:
            path = tmp / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"kp-native-fixture\n")
        for crate in RUST_CRATES:
            path = tmp / "rust" / crate / "target" / "release" / crate
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"kp-native-fixture\n")


def _statement(tmp: Path, *, bad: str | None = None, natives: bool = False) -> dict:
    files = {
        "sbom-application.cdx.json": tmp / "sbom/sbom-application.cdx.json",
        "sbom-runtime.cdx.json": tmp / "sbom/sbom-runtime.cdx.json",
        "local-provenance.json": tmp / "provenance/local-provenance.json",
    }
    if natives:
        for rel in GO_BINS + FPC_BINS:
            files[Path(rel).name] = tmp / rel
        for crate in RUST_CRATES:
            files[crate] = tmp / "rust" / crate / "target" / "release" / crate
    subjects = []
    for name, path in files.items():
        digest = _sha(path)
        if bad == name:
            digest = "0" * 64
        subjects.append({"name": name, "digest": {"sha256": digest}})
    return {
        "_type": "https://in-toto.io/Statement/v1",
        "predicateType": "https://slsa.dev/provenance/v1",
        "predicate": {"buildType": "test-fixture-not-a-github-builder"},
        "subject": subjects,
    }


def _run(
    args: list[str], tmp: Path, env_extra: dict[str, str] | None = None
) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["KP_ROOT"] = str(tmp)
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        ["python3", str(LIB / "kp_slsa.py"), *args],
        cwd=tmp,
        env=env,
        text=True,
        capture_output=True,
    )


class SlsaSubjectTests(unittest.TestCase):
    def test_missing_bundle_ok_without_require(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            proc = _run(["verify"], tmp)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("not SLSA", proc.stderr)

    def test_missing_bundle_fails_require(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            proc = _run(["verify", "--require"], tmp)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("missing bundle", proc.stderr)

    def test_digest_mismatch_fails(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            stmt = _statement(tmp, bad="sbom-application.cdx.json")
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(["verify", "--require"], tmp, {"KP_SLSA_BUNDLE": str(bundle)})
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("digest mismatch", proc.stderr)

    def test_matching_subjects_pass_without_claiming_crypto(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            stmt = _statement(tmp)
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(["verify", "--require"], tmp, {"KP_SLSA_BUNDLE": str(bundle)})
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_require_signature_rejects_unsigned_statement(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            stmt = _statement(tmp)
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(
                ["verify", "--require", "--require-signature"],
                tmp,
                {"KP_SLSA_BUNDLE": str(bundle)},
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("DSSE", proc.stderr)

    def test_dsse_empty_signatures_fail_require_signature(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            stmt = _statement(tmp)
            payload = base64.b64encode(json.dumps(stmt).encode()).decode()
            envelope = {
                "payloadType": "application/vnd.in-toto+json",
                "payload": payload,
                "signatures": [],
            }
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(envelope) + "\n", encoding="utf-8")
            proc = _run(
                ["verify", "--require", "--require-signature"],
                tmp,
                {"KP_SLSA_BUNDLE": str(bundle)},
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("signatures empty", proc.stderr)

    def test_local_provenance_schema_is_not_slsa(self) -> None:
        env = os.environ.copy()
        env["KP_ROOT"] = str(REPO)
        with tempfile.TemporaryDirectory() as raw:
            out = Path(raw) / "p.json"
            env["KP_PROVENANCE_OUT"] = str(out)
            subprocess.run(
                ["python3", str(LIB / "kp_provenance.py"), "emit"],
                cwd=REPO,
                check=True,
                env=env,
            )
            doc = json.loads(out.read_text(encoding="utf-8"))
            self.assertEqual(doc["schema"], "keen-platypus.local-provenance.v1")
            self.assertIs(doc["signed_slsa"], False)
            self.assertNotIn("slsa.dev", json.dumps(doc))

    def test_require_binaries_fails_when_natives_missing(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp)
            stmt = _statement(tmp)
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(
                ["verify", "--require", "--require-binaries"],
                tmp,
                {"KP_SLSA_BUNDLE": str(bundle)},
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("required native artifact missing", proc.stderr)

    def test_matching_native_subjects_pass_require_binaries(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp, natives=True)
            stmt = _statement(tmp, natives=True)
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(
                ["verify", "--require", "--require-binaries"],
                tmp,
                {"KP_SLSA_BUNDLE": str(bundle)},
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_native_digest_mismatch_fails(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp, natives=True)
            stmt = _statement(tmp, natives=True, bad="kp-recon")
            bundle = tmp / "provenance/kp.intoto.jsonl"
            bundle.write_text(json.dumps(stmt) + "\n", encoding="utf-8")
            proc = _run(
                ["verify", "--require", "--require-binaries"],
                tmp,
                {"KP_SLSA_BUNDLE": str(bundle)},
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("digest mismatch", proc.stderr)

    def test_release_upload_paths_fail_closed_without_bundle(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp, natives=True)
            proc = _run(["write-subjects", "--require-binaries"], tmp)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            proc = _run(["release-upload-paths", "--require-binaries"], tmp)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("release upload missing", proc.stderr)

    def test_release_upload_paths_include_natives_and_sidecars(self) -> None:
        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            _stage(tmp, natives=True)
            proc = _run(["write-subjects", "--require-binaries"], tmp)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            (tmp / "provenance/kp.intoto.jsonl").write_text("{}\n", encoding="utf-8")
            proc = _run(["release-upload-paths", "--require-binaries"], tmp)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            lines = [ln for ln in proc.stdout.splitlines() if ln.strip()]
            self.assertIn("sbom/sbom-application.cdx.json", lines)
            self.assertIn("go/kp-recon/kp-recon", lines)
            self.assertIn("provenance/kp.intoto.jsonl", lines)
            self.assertIn("provenance/release-subjects.json", lines)
