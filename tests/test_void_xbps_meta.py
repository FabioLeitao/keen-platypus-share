"""Void xbps metadata (#369): version mapping and dependencies read from the staged tree."""

from __future__ import annotations

import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
_SPEC = importlib.util.spec_from_file_location(
    "xbps_meta", ROOT / "packaging" / "void" / "xbps_meta.py"
)
assert _SPEC and _SPEC.loader
xbps_meta = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(xbps_meta)


def _elf(path: Path, body: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x7fELF" + body)


class VersionTest(unittest.TestCase):
    def test_mapping(self) -> None:
        for pep440, xbps in (
            ("0.1.0", "0.1.0"),
            ("0.1.0a1", "0.1.0alpha1"),
            ("0.1.0b2", "0.1.0beta2"),
            ("0.1.0rc1", "0.1.0rc1"),
            ("0.1.0.post1", "0.1.0.post1"),
        ):
            with self.subTest(pep440):
                self.assertEqual(xbps_meta.xbps_version(pep440), xbps)

    def test_refuses_other_forms(self) -> None:
        for bad in ("0.1.0-1", "0.1.0.dev1", "0.1.0+local", "", "0.1_0"):
            with self.subTest(bad), self.assertRaises(ValueError):
                xbps_meta.xbps_version(bad)


class TreeTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tree = Path(tmp.name)

    def test_floor_when_binaries_need_less(self) -> None:
        _elf(self.tree / "go/a", b"\0GLIBC_2.2.5\0GLIBC_2.34\0")
        self.assertEqual(xbps_meta.depends(self.tree), "python3>=3.9_1 glibc>=2.34_1")

    def test_newest_symbol_and_libgcc(self) -> None:
        _elf(self.tree / "go/a", b"\0GLIBC_2.9\0")
        _elf(self.tree / "rust/b", b"\0libgcc_s.so.1\0GLIBC_2.39\0")
        self.assertEqual(
            xbps_meta.depends(self.tree), "python3>=3.9_1 glibc>=2.39_1 libgcc>=0"
        )

    def test_text_files_do_not_count(self) -> None:
        _elf(self.tree / "go/a", b"")
        (self.tree / "notes.md").write_text("GLIBC_2.99 libgcc_s.so.1")
        self.assertEqual(xbps_meta.depends(self.tree), "python3>=3.9_1 glibc>=2.34_1")

    def test_refuses_a_tree_without_binaries(self) -> None:
        with self.assertRaises(ValueError):
            xbps_meta.depends(self.tree)

    def _refused(self, script: str, *args: str) -> str:
        proc = subprocess.run(
            [str(ROOT / "scripts" / "release" / script), *args],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 2, proc.stderr)
        return proc.stderr

    def test_build_refuses_a_missing_tree(self) -> None:
        out = self.tree / "out"
        err = self._refused(
            "build-void.sh", "--stage", str(self.tree / "nope"), "--out", str(out)
        )
        self.assertIn("stage-tree.sh", err)
        self.assertFalse(out.exists())

    def test_smoke_refuses_a_missing_package(self) -> None:
        err = self._refused("smoke-void.sh", "--repo", str(self.tree))
        self.assertIn("build-void.sh", err)


if __name__ == "__main__":
    unittest.main()
