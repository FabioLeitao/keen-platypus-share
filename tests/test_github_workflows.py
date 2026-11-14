"""The go test, vet, and fmt gate covers tui/ locally and in CI."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]


class GoRewriteIncludesTui(unittest.TestCase):
    def test_check_all_runs_tui(self) -> None:
        text = (REPO / "scripts" / "check-all.sh").read_text(encoding="utf-8")
        self.assertIn('"$REPO_ROOT"/go/*/ "$REPO_ROOT"/tui/', text)
        self.assertIn('gate "go test+vet+fmt (go/*, tui)"', text)

    def test_security_workflow_runs_tui(self) -> None:
        text = (REPO / ".github" / "workflows" / "security.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn("name: go test+vet+fmt (go/*, tui)", text)
        self.assertIn("for dir in go/*/ tui/ ; do", text)


class LicenseOverrideRebuildInCI(unittest.TestCase):
    def test_fpcunit_job_runs_the_rebuild(self) -> None:
        text = (REPO / ".github" / "workflows" / "security.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn('"$GITHUB_WORKSPACE/scripts/license-override-rebuild.sh"', text)

    def test_ci_parity_runs_the_rebuild(self) -> None:
        text = (REPO / "scripts" / "ci-parity.sh").read_text(encoding="utf-8")
        self.assertIn('"$SRC/scripts/license-override-rebuild.sh"', text)


class GitleaksCanaryWired(unittest.TestCase):
    def test_check_all_runs_the_canary(self) -> None:
        text = (REPO / "scripts" / "check-all.sh").read_text(encoding="utf-8")
        self.assertIn('"$REPO_ROOT/scripts/gitleaks-canary.sh"', text)

    def test_security_workflow_runs_the_canary(self) -> None:
        text = (REPO / ".github" / "workflows" / "security.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn("./scripts/gitleaks-canary.sh", text)


class NoRetiredRunnerLabels(unittest.TestCase):
    """GitHub retired the macOS 14 image on 2026-11-02 (labels macos-14, -large, -xlarge).

    A job on a retired label is cancelled before it starts, so the macOS smoke
    leg silently stops running. Source: github.blog/changelog/2026-10-01-github-actions-macos-14-runner-image-retirement
    """

    def test_no_workflow_uses_a_retired_macos_label(self) -> None:
        for wf in sorted((REPO / ".github" / "workflows").glob("*.y*ml")):
            text = wf.read_text(encoding="utf-8")
            self.assertIsNone(
                re.search(r"\bmacos-14", text),
                f"{wf.name} uses a retired macOS 14 runner label",
            )

    def test_host_run_matrix_keeps_a_macos_leg(self) -> None:
        text = (REPO / ".github" / "workflows" / "security.yml").read_text(
            encoding="utf-8"
        )
        m = re.search(r"host-run-matrix:.*?os:\s*\[([^\]]*)\]", text, re.S)
        self.assertIsNotNone(m, "host-run-matrix os list not found")
        legs = [x.strip() for x in m.group(1).split(",")]
        self.assertTrue(
            any(leg.startswith("macos-") for leg in legs),
            f"host-run-matrix lost its macOS leg: {legs}",
        )


if __name__ == "__main__":
    unittest.main()
