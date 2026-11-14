"""The confinement table names every production site the inventory measured."""

import os
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NEEDLES = (
    "go/kpgit/git.go",
    "go/kpreview/diff_grounding.go",
    "go/kpreview/safepath.go",
    "go/kp-striker/kp_striker.go",
    "go/kp-publish/publish.go",
)


class ConfinementInventoryTest(unittest.TestCase):
    def test_table_names_measured_sites(self):
        path = Path(os.environ.get("CONFINEMENT_DOC", ROOT / "docs" / "CONFINEMENT.md"))
        text = path.read_text(encoding="utf-8")
        for needle in NEEDLES:
            self.assertIn(needle, text, needle)


if __name__ == "__main__":
    unittest.main()
