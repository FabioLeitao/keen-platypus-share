"""Guard: backtick doc paths with §\"Heading\" must resolve to a heading in the cited file."""

from __future__ import annotations

import re
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

# `docs/foo.md` §"Section title" (ADR and plan style).
SECTION_CITATION_RE = re.compile(r"`(docs/[^`]+\.md)`\s*§\s*\"([^\"]+)\"")

HEADING_LINE_RE = re.compile(r"^#{1,6}\s+")


def _scan_roots(repo_root: Path) -> list[Path]:
    roots: list[Path] = []
    docs = repo_root / "docs"
    if docs.is_dir():
        roots.extend(sorted(docs.rglob("*.md")))
    for name in ("README.md", "README.pt_BR.md"):
        p = repo_root / name
        if p.is_file():
            roots.append(p)
    skills = repo_root / "skills"
    if skills.is_dir():
        roots.extend(sorted(skills.rglob("*.md")))
    return roots


def _heading_contains(text: str, needle: str) -> bool:
    for line in text.splitlines():
        if HEADING_LINE_RE.match(line) and needle in line:
            return True
    return False


def collect_section_citation_errors(repo_root: Path) -> list[str]:
    errors: list[str] = []
    for path in _scan_roots(repo_root):
        try:
            body = path.read_text(encoding="utf-8")
        except OSError as exc:
            errors.append(f"{path}: cannot read: {exc}")
            continue
        rel_citing = path.relative_to(repo_root).as_posix()
        for cited_rel, heading in SECTION_CITATION_RE.findall(body):
            cited_path = repo_root / cited_rel
            if not cited_path.is_file():
                errors.append(
                    f'{rel_citing}: cited file missing: {cited_rel} (§"{heading}")'
                )
                continue
            cited_text = cited_path.read_text(encoding="utf-8")
            if not _heading_contains(cited_text, heading):
                errors.append(
                    f'{rel_citing}: no heading contains §"{heading}" in {cited_rel}'
                )
    return errors


class SectionCitationGuard(unittest.TestCase):
    def test_section_citations_resolve_to_headings(self) -> None:
        errors = collect_section_citation_errors(REPO_ROOT)
        self.assertEqual(errors, [], "\n".join(errors))

    def test_mutation_broken_citation_is_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            cited = root / "docs" / "sample.md"
            cited.parent.mkdir(parents=True)
            cited.write_text("# Sample\n\n## Real section\n", encoding="utf-8")
            citing = root / "docs" / "cite.md"
            citing.write_text(
                'Broken: `docs/sample.md` §"Ghost heading"\n', encoding="utf-8"
            )
            errors = collect_section_citation_errors(root)
            self.assertTrue(
                any("Ghost heading" in e for e in errors),
                f"expected failure for missing heading, got: {errors}",
            )
            citing.write_text(
                'OK: `docs/sample.md` §"Real section"\n', encoding="utf-8"
            )
            self.assertEqual(collect_section_citation_errors(root), [])


if __name__ == "__main__":
    unittest.main()
