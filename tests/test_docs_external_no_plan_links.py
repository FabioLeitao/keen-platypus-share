"""Guardrail: external-tier Markdown must not link into planning/PMO paths.

Plans remain in the public tree under docs/plans/, but buyer-facing, legal,
and integrator docs should not offer one-click navigation into execution
detail. Allowed entry points stay in docs/README (Plans and PMO),
docs/ops/, CONTRIBUTING, AGENTS.md, and plan files themselves.

Mirrors Data Boar tests/test_docs_external_no_plan_links.py (ADR-0004).
Keen Platypus record: ADR-0011 Decision 8.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

_ROOT_MD_SKIP_PLAN_LINK_GUARD: frozenset[str] = frozenset(
    ("CONTRIBUTING.md", "CONTRIBUTING.pt_BR.md", "AGENTS.md")
)

MD_LINK_RE = re.compile(r"\[([^\]]*)\]\(([^)]+)\)")


def _forbidden_plan_url(url: str) -> bool:
    raw = url.strip().split()[0].strip("<>")
    low = raw.lower()
    if ".cursor/plans" in low:
        return True
    if "/plans/" in low or low.startswith("plans/"):
        return True
    return False


def _docs_path_skips_plan_link_guard(rel_posix: str) -> bool:
    # KP has no COLLABORATION_TEAM / TALENT_POOL guides yet; hook for future paths.
    return False


def iter_external_tier_markdown_files() -> list[Path]:
    """Product / external-tier docs; excludes hub, ops, plans, ADR tree."""
    allowlist_docs = {
        REPO_ROOT / "docs" / "README.md",
        REPO_ROOT / "docs" / "README.pt_BR.md",
    }
    out: list[Path] = []
    docs_root = REPO_ROOT / "docs"
    if docs_root.is_dir():
        for path in sorted(docs_root.rglob("*.md")):
            if path in allowlist_docs:
                continue
            rel = path.relative_to(REPO_ROOT)
            parts = rel.parts
            if len(parts) >= 2 and parts[1] in ("ops", "plans"):
                continue
            if len(parts) >= 2 and parts[:2] == ("docs", "adr"):
                continue
            if len(parts) >= 3 and parts[:3] == ("docs", "plans", "evidence"):
                continue
            if len(parts) >= 2 and parts[:2] == ("docs", "private.example"):
                continue
            if len(parts) >= 2 and parts[:2] == ("docs", "private"):
                continue
            rel_posix = rel.as_posix()
            if _docs_path_skips_plan_link_guard(rel_posix):
                continue
            out.append(path)
    for name in (
        "README.md",
        "README.pt_BR.md",
        "SECURITY.md",
        "SECURITY.pt_BR.md",
        "SETUP.md",
        "SETUP.pt_BR.md",
        "QUICKSTART.md",
        "QUICKSTART.pt_BR.md",
    ):
        if name in _ROOT_MD_SKIP_PLAN_LINK_GUARD:
            continue
        p = REPO_ROOT / name
        if p.is_file():
            out.append(p)
    return sorted(set(out))


class TestDocsExternalNoPlanLinks(unittest.TestCase):
    def test_external_tier_markdown_has_no_plan_links(self) -> None:
        for md_path in iter_external_tier_markdown_files():
            rel = md_path.relative_to(REPO_ROOT).as_posix()
            with self.subTest(path=rel):
                text = md_path.read_text(encoding="utf-8")
                violations: list[str] = []
                for match in MD_LINK_RE.finditer(text):
                    target = match.group(2)
                    if _forbidden_plan_url(target):
                        violations.append(target.strip().split()[0])
                self.assertFalse(
                    violations,
                    f"{rel} links into plans/ or .cursor/plans — "
                    f"replace with product docs or plain text. Targets: {violations!r}",
                )

    def test_workflow_docs_excluded_from_external_tier_scan(self) -> None:
        paths = {p.resolve() for p in iter_external_tier_markdown_files()}
        self.assertNotIn((REPO_ROOT / "AGENTS.md").resolve(), paths)
        self.assertNotIn((REPO_ROOT / "docs" / "README.md").resolve(), paths)
        self.assertNotIn(
            (REPO_ROOT / "docs" / "plans" / "PLANS_HUB.md").resolve(), paths
        )
        self.assertNotIn(
            (
                REPO_ROOT
                / "docs"
                / "adr"
                / "ADR-0011-documentation-policy-bilingual.md"
            ).resolve(),
            paths,
        )

    def test_forbidden_url_detector(self) -> None:
        self.assertTrue(_forbidden_plan_url("plans/PLAN_X.md"))
        self.assertTrue(_forbidden_plan_url("../plans/PLANS_TODO.md"))
        self.assertTrue(_forbidden_plan_url("docs/plans/foo.md"))
        self.assertTrue(_forbidden_plan_url(".cursor/plans/foo.md"))
        self.assertFalse(_forbidden_plan_url("README.md"))
        self.assertFalse(_forbidden_plan_url("ops/COMMIT_AND_PR.md"))
        self.assertFalse(
            _forbidden_plan_url("adr/ADR-0011-documentation-policy-bilingual.md")
        )


if __name__ == "__main__":
    unittest.main()
