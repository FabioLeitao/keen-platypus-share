from __future__ import annotations

import re
import unittest
from collections import Counter
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
ADR_DIR = REPO / "docs" / "adr"
# Table data rows only: | [NNNN](ADR-NNNN-slug.md) | Title | Status |
TABLE_ROW = re.compile(
    r"^\| \[(\d{4})\]\((ADR-(\d{4})-[^)\s]+\.md)\)\s+\|",
    re.MULTILINE,
)


def _adr_files() -> list[str]:
    return sorted(p.name for p in ADR_DIR.glob("ADR-*.md"))


def _table_rows(readme: str) -> list[tuple[str, str, str]]:
    return [(m.group(1), m.group(2), m.group(3)) for m in TABLE_ROW.finditer(readme)]


class AdrReadmeIndexTests(unittest.TestCase):
    def test_readme_table_lists_every_adr_file_exactly_once(self) -> None:
        files = _adr_files()
        self.assertTrue(files, "no ADR-*.md files")
        readme = (ADR_DIR / "README.md").read_text(encoding="utf-8")
        rows = _table_rows(readme)
        self.assertEqual(
            len(rows),
            len(files),
            msg=f"table row count {len(rows)} != ADR file count {len(files)}",
        )
        nums = [n for n, _fn, _fnn in rows]
        names = [fn for _n, fn, _fnn in rows]
        file_nums = [fn.split("-")[1] for fn in files]
        dup_nums = [n for n, c in Counter(nums).items() if c != 1]
        dup_names = [n for n, c in Counter(names).items() if c != 1]
        self.assertEqual(
            dup_nums, [], msg=f"ADR numbers not exactly once in table: {dup_nums}"
        )
        self.assertEqual(
            dup_names, [], msg=f"ADR filenames not exactly once in table: {dup_names}"
        )
        self.assertEqual(sorted(names), files)
        self.assertEqual(sorted(nums), sorted(file_nums))
        for display, filename, file_num in rows:
            self.assertEqual(
                display, file_num, msg=f"link text {display} != {filename}"
            )
            self.assertTrue(
                filename.startswith(f"ADR-{display}-"),
                msg=f"{filename} does not start with ADR-{display}-",
            )

    def test_readme_does_not_link_missing_adr_files(self) -> None:
        readme = (ADR_DIR / "README.md").read_text(encoding="utf-8")
        existing = set(_adr_files())
        dangling = [fn for _n, fn, _fnn in _table_rows(readme) if fn not in existing]
        self.assertEqual(
            dangling, [], msg=f"README table links missing ADR files: {dangling}"
        )
