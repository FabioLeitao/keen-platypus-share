"""The clean-room PATH follows the workflow and the Ubuntu 24.04 image."""

from __future__ import annotations

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


def print_path(test: unittest.TestCase, job: str) -> Path:
    """Run ``ci-parity.sh --print-path JOB`` under a throwaway TMPDIR.

    The script leaves the room for its caller (kp-ci-parity-path.*). TMPDIR
    points at a directory this test removes, so no room outlives it (#461).
    """
    tmp = tempfile.TemporaryDirectory()
    test.addCleanup(tmp.cleanup)
    env = os.environ.copy()
    env["TMPDIR"] = tmp.name
    proc = subprocess.run(
        ["bash", "scripts/ci-parity.sh", "--print-path", job],
        cwd=REPO,
        check=True,
        capture_output=True,
        text=True,
        env=env,
    )
    room = Path(proc.stdout.strip().splitlines()[-1])
    test.assertEqual(Path(tmp.name), room.parent)
    return room


class CiParityPath(unittest.TestCase):
    def test_bats_job_keeps_image_shellcheck_and_gh_and_omits_gitleaks(self) -> None:
        room = print_path(self, "kp-bins-hermetic")
        names = {p.name for p in room.iterdir()}
        self.assertIn("shellcheck", names)
        self.assertIn("gh", names)
        self.assertIn("bats", names)
        # run-kp-tests.sh runs the bats files in parallel; bats --jobs needs GNU parallel (a perl script).
        self.assertIn("parallel", names)
        self.assertIn("perl", names)
        self.assertIn("fpc", names)
        self.assertIn("go", names)
        self.assertIn("cargo", names)
        self.assertIn("awk", names)
        self.assertIn("gawk", names)
        self.assertIn("python3", names)
        self.assertIn("cc", names)
        self.assertIn("ld", names)
        self.assertIn("curl", names)
        self.assertIn("openssl", names)
        self.assertNotIn("gitleaks", names)
        self.assertNotIn("bandit", names)
        self.assertNotIn("ruff", names)
        self.assertNotIn("semgrep", names)

    def test_fpc_job_links_ld_from_fp_compiler_depends(self) -> None:
        room = print_path(self, "fpc-rewrite")
        names = {p.name for p in room.iterdir()}
        self.assertIn("fpc", names)
        self.assertIn("ld", names)
        self.assertNotIn("gitleaks", names)


class ImageAlternatives(unittest.TestCase):
    def test_a_link_joins_the_room_when_any_hop_of_its_chain_is_there(self) -> None:
        """The runner has cc -> alternatives/cc -> gcc -> gcc-13, and the room lists gcc and gcc-14.

        Asking only for the last hop left cc out on ubuntu-24.04 and kept it on a gcc-14 host.
        """
        script = (REPO / "scripts/ci-parity.sh").read_text(encoding="utf-8")
        start = script.index("chain_meets_room() {")
        function = script[start : script.index("\n}\n", start) + 3]
        with tempfile.TemporaryDirectory() as tmp:
            host, alt, room = (Path(tmp, d) for d in ("bin", "alternatives", "room"))
            for directory in (host, alt, room):
                directory.mkdir()
            for name in ("gcc-13", "vim.basic"):
                (host / name).touch(mode=0o755)
            (host / "gcc").symlink_to("gcc-13")
            (alt / "cc").symlink_to(host / "gcc")
            (host / "cc").symlink_to(alt / "cc")
            (alt / "vi").symlink_to(host / "vim.basic")
            (host / "vi").symlink_to(alt / "vi")
            (room / "gcc").symlink_to(host / "gcc")
            for name, code in (("cc", 0), ("vi", 1), ("gcc-13", 1)):
                proc = subprocess.run(
                    [
                        "bash",
                        "-c",
                        function + 'chain_meets_room "$1" "$2"',
                        "_",
                        str(room),
                        str(host / name),
                    ],
                    check=False,
                )
                self.assertEqual(code, proc.returncode, name)


class PrintPathArguments(unittest.TestCase):
    def test_print_path_rejects_an_extra_argument(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            env = os.environ.copy()
            env["TMPDIR"] = tmp
            proc = subprocess.run(
                ["bash", "scripts/ci-parity.sh", "--print-path", "go-rewrite", "extra"],
                cwd=REPO,
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(proc.returncode, 2, proc.stderr)
            self.assertIn("argumento inesperado: extra", proc.stderr)
            self.assertIn("Uso:", proc.stderr)
            self.assertEqual(list(Path(tmp).iterdir()), [])


if __name__ == "__main__":
    unittest.main()
