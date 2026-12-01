"""Test the --print-go-toolchain option of check-all.sh."""

from __future__ import annotations

import os
import subprocess
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


class CheckAllToolchain(unittest.TestCase):
    def test_default_environment_prints_min_toolchain_with_auto(
        self,
    ) -> None:
        env = os.environ.copy()
        env.pop("GOTOOLCHAIN", None)
        env.pop("KP_GO_MIN_TOOLCHAIN", None)
        proc = subprocess.run(
            ["bash", "scripts/check-all.sh", "--print-go-toolchain"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
        )
        self.assertEqual(0, proc.returncode)
        last_line = proc.stdout.strip().splitlines()[-1]
        self.assertEqual("go1.27.4+auto", last_line)

    def test_empty_gototoolchain_counts_as_unset(self) -> None:
        env = os.environ.copy()
        env["GOTOOLCHAIN"] = ""
        env.pop("KP_GO_MIN_TOOLCHAIN", None)
        proc = subprocess.run(
            ["bash", "scripts/check-all.sh", "--print-go-toolchain"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
        )
        self.assertEqual(0, proc.returncode)
        last_line = proc.stdout.strip().splitlines()[-1]
        self.assertEqual("go1.27.4+auto", last_line)

    def test_go_toolchain_variable_override_with_high_value(self) -> None:
        env = os.environ.copy()
        env["GOTOOLCHAIN"] = "go1.99.9"
        env.pop("KP_GO_MIN_TOOLCHAIN", None)
        proc = subprocess.run(
            ["bash", "scripts/check-all.sh", "--print-go-toolchain"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
        )
        self.assertEqual(0, proc.returncode)
        last_line = proc.stdout.strip().splitlines()[-1]
        self.assertEqual("go1.99.9", last_line)

    def test_kp_go_min_toolchain_override_without_gototoolchain(self) -> None:
        env = os.environ.copy()
        env.pop("GOTOOLCHAIN", None)
        env["KP_GO_MIN_TOOLCHAIN"] = "go1.27.9"
        proc = subprocess.run(
            ["bash", "scripts/check-all.sh", "--print-go-toolchain"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
        )
        self.assertEqual(0, proc.returncode)
        last_line = proc.stdout.strip().splitlines()[-1]
        self.assertEqual("go1.27.9+auto", last_line)


if __name__ == "__main__":
    unittest.main()
