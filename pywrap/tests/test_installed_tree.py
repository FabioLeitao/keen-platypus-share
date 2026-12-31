"""Installed layouts: the wheel payload and /usr/lib/keen-platypus with /usr/bin symlinks (#369)."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src"
sys.path.insert(0, str(SRC))

from keen_platypus import __version__  # noqa: E402
from keen_platypus.dispatch import (  # noqa: E402
    _resolve_repo_root_and_binary,
    bundled_binary,
    platform_tag,
)


def make_tree(root: Path) -> Path:
    """A minimal install tree: the marker, one tool and its bin/ dispatcher."""
    tool = root / "go" / "kp-redact" / "kp-redact"
    tool.parent.mkdir(parents=True)
    tool.write_text("#!/bin/sh\necho native:$1\nexit 7\n", encoding="utf-8")
    tool.chmod(0o755)
    marker = root / "go" / "kp-recon" / "go.mod"
    marker.parent.mkdir(parents=True)
    marker.write_text("module x\n", encoding="utf-8")
    pkg = root / "pywrap" / "src" / "keen_platypus"
    pkg.mkdir(parents=True)
    for name in ("__init__.py", "dispatch.py"):
        (pkg / name).write_bytes((SRC / "keen_platypus" / name).read_bytes())
    wrapper = root / "bin" / "kp-redact"
    wrapper.parent.mkdir()
    repo_bin = Path(__file__).resolve().parents[2] / "bin" / "kp-redact"
    wrapper.write_bytes(repo_bin.read_bytes())
    wrapper.chmod(0o755)
    return tool


@unittest.skipIf(os.name == "nt", "POSIX symlinks and shell stub")
class InstalledTreeTests(unittest.TestCase):
    def test_symlink_on_path_finds_the_install_tree(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "lib" / "keen-platypus"
            make_tree(root)
            link = Path(td) / "usr-bin" / "kp-redact"
            link.parent.mkdir()
            link.symlink_to(root / "bin" / "kp-redact")
            env = {**os.environ, "KP_RUN_NO_OTEL": "1"}
            env.pop("KP_NATIVE_BIN", None)
            proc = subprocess.run(
                [sys.executable, str(link), "arg"],
                capture_output=True,
                text=True,
                env=env,
                cwd=td,
                check=False,
            )
            self.assertEqual(
                (proc.stdout, proc.returncode), ("native:arg\n", 7), proc.stderr
            )

    def test_wheel_payload_mirrors_the_repo_layout(self) -> None:
        tag = platform_tag()
        self.assertIsNotNone(tag)
        with tempfile.TemporaryDirectory() as td:
            pkg = Path(td)
            tool = make_tree(pkg / "payloads" / str(tag))
            self.assertEqual(bundled_binary("kp-redact", str(tag), pkg), tool)
            self.assertIsNone(bundled_binary("kp-health", str(tag), pkg))

    def test_checkout_still_resolves_without_payload(self) -> None:
        repo = Path(__file__).resolve().parents[2]
        root, _ = _resolve_repo_root_and_binary(
            "kp-redact", argv0=repo / "bin" / "kp-redact"
        )
        self.assertEqual(root, repo)


class VersionTests(unittest.TestCase):
    def test_kp_version_is_the_release_version(self) -> None:
        proc = subprocess.run(
            [
                sys.executable,
                "-c",
                "from keen_platypus.dispatch import main_kp; main_kp()",
                "--version",
            ],
            capture_output=True,
            text=True,
            env={**os.environ, "PYTHONPATH": str(SRC)},
            check=False,
        )
        self.assertEqual(
            (proc.stdout, proc.returncode),
            (f"keen-platypus {__version__}\n", 0),
            proc.stderr,
        )


if __name__ == "__main__":
    unittest.main()
