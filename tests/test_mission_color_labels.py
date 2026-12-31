"""Guard: a blue stage must not be labelled purple (ADR-0009, amendment of 2026-10-09, #452).

Stages 1 and 2 (`kp-recon`, `kp-vuln-scan`) and the `security-recon` skill are blue. Purple is the
red ↔ blue loop and no pipeline stage is purple, so the word itself is legal: the guard looks for
purple used as the label of recon or of a vulnerability scan.

Out of scope, because they record what was true or decided at the time: docs/plans, docs/adr,
docs/desenho and recorded runs under tests/fixtures.
"""

from __future__ import annotations

import re
import subprocess
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

HISTORICAL = (
    "docs/plans/",
    "docs/adr/",
    "docs/desenho/",
    "tests/fixtures/",
    ".claude/",
)
SELF = "tests/test_mission_color_labels.py"

PURPLE = r"purple(?:[- ]team)?"
BLUE_STAGE_IS_PURPLE = re.compile(
    "|".join(
        (
            # "purple-team/blue-team", "blue-team / purple-team": one label for two missions
            rf"{PURPLE}\s*/\s*blue\b",
            rf"\bblue(?:[- ]team)?\s*/\s*{PURPLE}",
            # "purple-team vuln scan", "purple-team network reconnaissance"
            r"purple[- ]team\s+(?:\w+\s+)?(?:recon|vuln|scan)",
            # "kp-vuln-scan (purple-team)"
            rf"kp-(?:recon|vuln-scan)\b`?\s*[(:]\s*{PURPLE}",
            # "Stage 2 is purple", "Estágio 1: purple"
            rf"(?:stage|estágio)\s+[12]\b(?:\s+\([^)]*\))?\s*(?:is|é|:|—|-)\s*\**{PURPLE}",
        )
    ),
    re.IGNORECASE,
)


def _violations(name: str, text: str) -> list[str]:
    return [
        f"{name}:{n}: {line.strip()[:160]}"
        for n, line in enumerate(text.splitlines(), 1)
        if BLUE_STAGE_IS_PURPLE.search(line)
    ]


def _tracked_files() -> list[str]:
    out = subprocess.run(
        ["git", "-C", str(REPO_ROOT), "ls-files", "-z"], check=True, capture_output=True
    ).stdout.decode("utf-8")
    return [
        name
        for name in out.split("\0")
        if name and name != SELF and not name.startswith(HISTORICAL)
    ]


class MissionColorLabelGuard(unittest.TestCase):
    def test_no_blue_stage_is_labelled_purple(self) -> None:
        names = _tracked_files()
        self.assertIn("skills/security-recon/SKILL.md", names, "scan list is broken")
        found: list[str] = []
        for name in names:
            path = REPO_ROOT / name
            if not path.is_file():
                continue
            raw = path.read_bytes()
            if b"\0" in raw:  # binary
                continue
            found += _violations(name, raw.decode("utf-8", "replace"))
        self.assertEqual(
            found, [], "ADR-0009: recon and vuln scan are blue\n" + "\n".join(found)
        )

    def test_guard_catches_the_labels_of_issue_452(self) -> None:
        for line in (
            "=== kp-vuln-scan (purple-team): %s ===",
            "# Security Recon (purple-team / blue-team) — Keen Platypus pipeline",
            "home lab network — purple-team/blue-team recon exercise",
            "### Stage 2 — purple-team vulnerability scan (`kp-vuln-scan`)",
            "| 2 | Purple-team vuln scan | deterministic |",
            "Estágio 2 (`kp-vuln-scan`) é purple",
        ):
            with self.subTest(line=line):
                self.assertTrue(_violations("x", line))

    def test_guard_accepts_the_legal_uses_of_purple(self) -> None:
        for line in (
            "**purple team** = the red ↔ blue loop: red runs a technique, blue checks it",
            "Stage 2 (`kp-vuln-scan`) are **blue**. **Purple** is not a pipeline stage.",
            "Vulnerability scanning is blue. Purple is the red ↔ blue loop and is not a stage.",
            "| purple (red ↔ blue) | `kp-stage4 --cve FILE --confirm-escalate` |",
            "No pipeline stage is **white**, **orange**, or **purple**.",
        ):
            with self.subTest(line=line):
                self.assertEqual(_violations("x", line), [])


if __name__ == "__main__":
    unittest.main()
