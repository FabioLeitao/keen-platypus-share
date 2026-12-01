"""Shipped artifacts must not use third-party *-like mission labels (Greptile, etc.).

Inspiration prose in docs, README, and skill docs is intentionally out of scope (#204 AC4).
"""

from __future__ import annotations

import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

# Keen Platypus mission names: security-recon, code-review, deep-test — not vendor *-like labels.
FORBIDDEN_SUBSTRINGS = (
    "greptile-like",
    "metatron-like",
    "strix-like",
    "strix-lite",
)

# User-visible shipped surfaces (derived via git grep on tui/, fpc/common/kpreview*.pas,
# kpcodereviewpr.pas, go/kpreview/*.go — replaces retired go/kp-review-phased/phased.go).
SCAN_FILES = (
    REPO_ROOT / "tui" / "main.go",
    REPO_ROOT / "fpc" / "common" / "kpcodereviewpr.pas",
    REPO_ROOT / "fpc" / "common" / "kpreview.pas",
    REPO_ROOT / "fpc" / "common" / "kpreviewphased.pas",
    *sorted((REPO_ROOT / "fpc" / "common").glob("kpphased*.pas")),
    REPO_ROOT / "go" / "kpreview" / "strict_entrypoints.go",
    REPO_ROOT / "tests" / "bats" / "kp_code_review_pr_comment.bats",
)


def _collect_violations(paths: list[Path]) -> list[str]:
    violations: list[str] = []
    for path in paths:
        text = path.read_text(encoding="utf-8")
        lower = text.lower()
        for needle in FORBIDDEN_SUBSTRINGS:
            if needle in lower:
                violations.append(f"{path.relative_to(REPO_ROOT)} contains {needle!r}")
    return violations


def _require_scan_files() -> list[Path]:
    missing = [p for p in SCAN_FILES if not p.is_file()]
    if missing:
        rel = ", ".join(str(p.relative_to(REPO_ROOT)) for p in missing)
        raise AssertionError(f"scan list includes missing paths (guard broken): {rel}")
    return list(SCAN_FILES)


class ThirdPartyMissionLabelGuard(unittest.TestCase):
    def test_no_third_party_like_mission_labels_in_shipped_artifacts(self) -> None:
        paths = _require_scan_files()
        violations = _collect_violations(paths)
        self.assertEqual(violations, [], "\n".join(violations))

    def test_pr_comment_template_uses_keen_platypus_branding(self) -> None:
        pas = REPO_ROOT / "fpc" / "common" / "kpcodereviewpr.pas"
        self.assertTrue(pas.is_file(), f"missing {pas.relative_to(REPO_ROOT)}")
        text = pas.read_text(encoding="utf-8")
        self.assertIn("Keen Platypus — PR review (advisory)", text)
        self.assertNotIn("greptile", text.lower())


if __name__ == "__main__":
    unittest.main()
