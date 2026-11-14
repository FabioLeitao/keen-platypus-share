"""Issue #130 stays a steering line. This queue does not dispatch sidecars."""

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEXT = (ROOT / "docs" / "plans" / "PLANS_TODO.md").read_text(encoding="utf-8")


class LicenseSteeringTest(unittest.TestCase):
    def test_issue_130_does_not_dispatch(self):
        self.assertIn("does not dispatch Sage, Ferret, or Tortoise", TEXT)


if __name__ == "__main__":
    unittest.main()
