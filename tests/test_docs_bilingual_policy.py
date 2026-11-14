"""Guards for ADR-0011 bilingual documentation pairs and exempt paths.

Paired docs are listed explicitly in PAIRED_DOCS; in-scope docs still missing a mirror
are listed in BACKLOG (warning only until a content slice moves them to PAIRED_DOCS).
"""

from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

# English paths (repo-relative) that already have a verified pt-BR mirror + switchers.
PAIRED_DOCS: tuple[str, ...] = (
    "README.md",
    "QUICKSTART.md",
    "docs/README.md",
    "docs/PIPE.md",
    "docs/ISSUE_TAXONOMY.md",
    "docs/USAGE.md",
    "docs/TECH_GUIDE.md",
    "docs/TROUBLESHOOTING.md",
    "docs/RELEASE_PROVENANCE.md",
    "docs/RECEIPT_SCHEMA.md",
    "docs/deploy/DEPLOY.md",
    "docs/man/README.md",
    "docs/ASSURANCE_CASE.md",
    "docs/SOUL.md",
    "SETUP.md",
    "docs/LESSONS_LEARNED.md",
    "docs/OPERATOR_PLAYBOOK.md",
)

# In-scope human Markdown still missing a pt-BR pair (empty after Qb7 close-out, #253).
BACKLOG_DOCS: tuple[str, ...] = ()

_SWITCHER_HEAD_LINES = 25

_EN_SWITCHER = re.compile(
    r"\*\*Português \(Brasil\):\*\*\s*\[[^\]]+\.pt_BR\.md\]\([^)]+\.pt_BR\.md\)"
)
_PT_SWITCHER = re.compile(r"\*\*English:\*\*\s*\[[^\]]+\.md\]\([^)]+\.md\)")


def _pt_br_rel(en_rel: str) -> str:
    if not en_rel.endswith(".md"):
        raise ValueError(f"not an English .md path: {en_rel}")
    return f"{en_rel[:-3]}.pt_BR.md"


def _head(text: str) -> str:
    return "\n".join(text.splitlines()[:_SWITCHER_HEAD_LINES])


def _iter_pt_br_markdown_files() -> list[Path]:
    out: list[Path] = []
    for path in REPO_ROOT.rglob("*.pt_BR.md"):
        parts = set(path.parts)
        if ".git" in parts or "node_modules" in parts:
            continue
        out.append(path)
    return sorted(out, key=lambda p: str(p).lower())


def _rel(path: Path) -> str:
    return path.relative_to(REPO_ROOT).as_posix()


def _count_h2_headings_outside_fences(text: str) -> int:
    in_fence = False
    count = 0
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        if line.startswith("## "):
            count += 1
    return count


def _non_empty_line_count(text: str) -> int:
    return sum(1 for line in text.splitlines() if line.strip())


_MIN_PT_BR_LINE_RATIO = 0.6


def _is_forbidden_pt_br(rel_posix: str) -> bool:
    name = Path(rel_posix).name
    if name == "AGENTS.pt_BR.md":
        return True
    if name == "SKILL.pt_BR.md":
        return True
    if rel_posix.startswith("docs/adr/ADR-") and name.endswith(".pt_BR.md"):
        return True
    if name.startswith("PLAN_") and name.endswith(".pt_BR.md"):
        return True
    if name in ("PLANS_TODO.pt_BR.md", "PLANS_HUB.pt_BR.md"):
        return True
    if name.startswith("DECISION_") and name.endswith(".pt_BR.md"):
        return True
    return False


class DocsIndexExists(unittest.TestCase):
    def test_docs_readme_index_exists_in_both_languages(self) -> None:
        self.assertTrue((REPO_ROOT / "docs" / "README.md").is_file())
        self.assertTrue((REPO_ROOT / "docs" / "README.pt_BR.md").is_file())


class PairedDocsGuard(unittest.TestCase):
    def test_paired_docs_have_mirror_and_language_switchers(self) -> None:
        errors: list[str] = []
        for en_rel in PAIRED_DOCS:
            en_path = REPO_ROOT / en_rel
            pt_rel = _pt_br_rel(en_rel)
            pt_path = REPO_ROOT / pt_rel
            if not en_path.is_file():
                errors.append(f"missing English: {en_rel}")
                continue
            if not pt_path.is_file():
                errors.append(f"missing pt-BR mirror for {en_rel}: expected {pt_rel}")
                continue
            en_head = _head(en_path.read_text(encoding="utf-8"))
            pt_head = _head(pt_path.read_text(encoding="utf-8"))
            if not _EN_SWITCHER.search(en_head):
                errors.append(
                    f"{en_rel}: missing EN language switcher in first {_SWITCHER_HEAD_LINES} lines"
                )
            if not _PT_SWITCHER.search(pt_head):
                errors.append(
                    f"{pt_rel}: missing pt-BR language switcher in first {_SWITCHER_HEAD_LINES} lines"
                )
        self.assertEqual(errors, [], "\n".join(errors))


class PtBrStructureMirrorGuard(unittest.TestCase):
    def test_pt_br_pairs_match_english_structure_not_stubs(self) -> None:
        errors: list[str] = []
        for pt_path in _iter_pt_br_markdown_files():
            rel = _rel(pt_path)
            if _is_forbidden_pt_br(rel):
                continue
            en_rel = rel[: -len(".pt_BR.md")] + ".md"
            en_path = REPO_ROOT / en_rel
            if not en_path.is_file():
                continue
            en_text = en_path.read_text(encoding="utf-8")
            pt_text = pt_path.read_text(encoding="utf-8")
            en_h2 = _count_h2_headings_outside_fences(en_text)
            pt_h2 = _count_h2_headings_outside_fences(pt_text)
            if pt_h2 != en_h2:
                errors.append(
                    f"{rel}: expected {en_h2} level-2 headings (## ), found {pt_h2} "
                    f"(English: {en_rel})"
                )
            en_lines = _non_empty_line_count(en_text)
            pt_lines = _non_empty_line_count(pt_text)
            if en_lines and pt_lines < en_lines * _MIN_PT_BR_LINE_RATIO:
                errors.append(
                    f"{rel}: only {pt_lines} non-empty lines vs {en_lines} in {en_rel} "
                    f"(need at least {_MIN_PT_BR_LINE_RATIO:.0%})"
                )
        self.assertEqual(errors, [], "\n".join(errors))


class PtBrSiblingGuard(unittest.TestCase):
    def test_every_pt_br_file_has_english_sibling(self) -> None:
        errors: list[str] = []
        for pt_path in _iter_pt_br_markdown_files():
            rel = _rel(pt_path)
            if not rel.endswith(".pt_BR.md"):
                errors.append(f"unexpected pt-BR name: {rel}")
                continue
            en_rel = rel[: -len(".pt_BR.md")] + ".md"
            en_path = REPO_ROOT / en_rel
            if not en_path.is_file():
                errors.append(f"{rel}: no English sibling at {en_rel}")
        self.assertEqual(errors, [], "\n".join(errors))


class ExemptPtBrGuard(unittest.TestCase):
    def test_no_pt_br_for_exempt_english_only_surfaces(self) -> None:
        forbidden: list[str] = []
        for pt_path in _iter_pt_br_markdown_files():
            rel = _rel(pt_path)
            if _is_forbidden_pt_br(rel):
                forbidden.append(rel)
        self.assertEqual(
            forbidden,
            [],
            "pt-BR must not exist for plans, ADRs, AGENTS, or SKILL:\n"
            + "\n".join(forbidden),
        )


class BacklogWarning(unittest.TestCase):
    def test_backlog_docs_without_pair_print_warning(self) -> None:
        pending = [p for p in BACKLOG_DOCS if p not in PAIRED_DOCS]
        if pending:
            print(
                "WARNING: docs bilingual BACKLOG (no pt-BR pair yet): "
                + ", ".join(pending),
                file=sys.stderr,
            )


if __name__ == "__main__":
    unittest.main()
