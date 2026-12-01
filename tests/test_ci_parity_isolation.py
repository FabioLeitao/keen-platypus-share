"""Isolation test for ci-parity.sh --prove-isolation."""

from __future__ import annotations

import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


class CiParityIsolation(unittest.TestCase):
    def test_prove_isolation(self) -> None:
        """--prove-isolation must create isolated trees per job."""
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = os.environ.copy()
        env["TMPDIR"] = tmp.name
        proc = subprocess.run(
            ["bash", "scripts/ci-parity.sh", "--prove-isolation"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=60,
            env=env,
        )
        self.assertEqual(
            proc.returncode,
            0,
            f"comando falhou: stderr={proc.stderr}",
        )
        self.assertIn(
            "ci-parity: isolação provada",
            proc.stdout,
            f"output inesperado: stdout={proc.stdout}",
        )

    def test_unknown_option_exits_2(self) -> None:
        """Unknown option must exit 2 with usage message, not run parity."""
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = os.environ.copy()
        env["TMPDIR"] = tmp.name
        proc = subprocess.run(
            ["bash", "scripts/ci-parity.sh", "--prove-isolaton"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=10,
            env=env,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("opção desconhecida", proc.stderr)
        self.assertIn("Uso:", proc.stderr)
        self.assertEqual(
            os.listdir(tmp.name), [], "nada deve ser criado antes da validação"
        )

    def test_surplus_argument_exits_2(self) -> None:
        """Surplus argument after --prove-isolation must exit 2, not run proof."""
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = os.environ.copy()
        env["TMPDIR"] = tmp.name
        proc = subprocess.run(
            ["bash", "scripts/ci-parity.sh", "--prove-isolation", "bogus"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=30,
            env=env,
        )
        self.assertEqual(proc.returncode, 2)
        self.assertIn("argumento inesperado", proc.stderr)
        self.assertIn("Uso:", proc.stderr)
        self.assertEqual(
            os.listdir(tmp.name), [], "nada deve ser criado antes da validação"
        )

    def test_help_lists_every_accepted_option(self) -> None:
        """--help must list all accepted options."""
        proc = subprocess.run(
            ["bash", "scripts/ci-parity.sh", "--help"],
            cwd=REPO,
            capture_output=True,
            text=True,
            timeout=10,
        )
        self.assertEqual(proc.returncode, 0)
        self.assertIn("--print-path", proc.stdout)
        self.assertIn("--prove-negation", proc.stdout)
        self.assertIn("--prove-isolation", proc.stdout)

    def test_prove_negation_covers_issue_prep_stub(self) -> None:
        """--prove-negation must also prove the kp-issue-prep stub case (5.20 S6)."""
        text = (REPO / "scripts" / "ci-parity.sh").read_text(encoding="utf-8")
        self.assertIn("TestGhStderrNoiseIssueMode", text)
        self.assertIn("kp-issue-prep não encontrado", text)

    def test_fresh_src_adds_with_force_and_without_prune(self) -> None:
        """fresh_src must add with --force (own path only) and never prune globally."""
        text = (REPO / "scripts" / "ci-parity.sh").read_text(encoding="utf-8")
        body = re.search(
            r"^fresh_src\(\) \{\n(.*?)^\}\n", text, re.DOTALL | re.MULTILINE
        ).group(1)
        self.assertIn('git -C "$ROOT" worktree add --force --detach', body)
        self.assertNotIn("worktree prune", body)

    def test_every_job_starts_from_a_fresh_tree(self) -> None:
        """Each job function must call fresh_src to start from a clean tree."""
        text = (REPO / "scripts" / "ci-parity.sh").read_text(encoding="utf-8")
        for name in (
            "run_go_job",
            "run_fpc_job",
            "run_bats_job",
            "run_case_collisions",
        ):
            pattern = r"^" + name + r"\(\) \{\n  fresh_src\n"
            self.assertIsNotNone(
                re.search(pattern, text, re.MULTILINE),
                f"Job {name} does not call fresh_src at the start",
            )


if __name__ == "__main__":
    unittest.main()
