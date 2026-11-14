"""Guard: Brazilian Portuguese (pt-BR) docs must not use common European Portuguese markers.

Ported from DataBoar/data-boar ``tests/test_docs_pt_br_locale.py`` (read 2026-09-26 via
``gh api`` raw). KP uses ``unittest`` and ``python3 -m unittest discover -s tests`` via
``scripts/check-all.sh`` instead of pytest.

Scans ``**/*.pt_BR.md`` under the repo root (skips ``.git`` and ``node_modules``).
Policy: ADR-0011 and docs/README.md.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]


def _iter_pt_br_markdown_files() -> list[Path]:
    out: list[Path] = []
    for path in REPO_ROOT.rglob("*.pt_BR.md"):
        parts = set(path.parts)
        if ".git" in parts or "node_modules" in parts:
            continue
        out.append(path)
    return sorted(out, key=lambda p: str(p).lower())


def _line_is_locale_example(line: str) -> bool:
    """Skip lines that cite pt-PT only as a negative example."""
    if "como norma (ex.:" in line:
        return True
    if "não português europeu" in line.lower():
        return True
    if "*ficheiro*" in line or "*partilhar*" in line or "*secção*" in line:
        return True
    if "*por defeito*" in line:
        return True
    return False


# (label, regex) — word boundaries; avoid matching inside compartilhar/compartilhamento.
PT_PT_MARKERS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("ficheiro", re.compile(r"\bficheiros?\b", re.IGNORECASE)),
    (
        "partilha(r)?",
        re.compile(r"\bpartilh(ar|a|as|amos|em|ado|ada|ados|adas)\b", re.IGNORECASE),
    ),
    ("secção", re.compile(r"\bsecção\b", re.IGNORECASE)),
    ("acções", re.compile(r"\bacções\b", re.IGNORECASE)),
    ("sítio (web sense)", re.compile(r"\bsítio\b", re.IGNORECASE)),
    ("écran", re.compile(r"\bécrans?\b", re.IGNORECASE)),
    ("equipa", re.compile(r"\bequipa\b", re.IGNORECASE)),
    ("utilizador", re.compile(r"\butilizadores?\b", re.IGNORECASE)),
    ("artefacto", re.compile(r"\bartefactos?\b", re.IGNORECASE)),
    (
        "actualizar",
        re.compile(r"\bactualiza(r|ção|ções|va|vam|mos|ste|ram)\b", re.IGNORECASE),
    ),
    ("subscrição", re.compile(r"\bsubscri(ção|ções)\b", re.IGNORECASE)),
    ("aceder", re.compile(r"\baced(e|em|es|eu|emos|em)\b", re.IGNORECASE)),
    ("consola (IT)", re.compile(r"\bconsolas?\b", re.IGNORECASE)),
    ("tu (possessive plural)", re.compile(r"\btuas\b", re.IGNORECASE)),
    ("foste", re.compile(r"\bfoste\b", re.IGNORECASE)),
    ("podes", re.compile(r"\bpodes\b", re.IGNORECASE)),
    (
        "continua a + inf.",
        re.compile(r"\bcontinua\s+a\s+(usar|precisar|fazer|ter|ser)\b", re.IGNORECASE),
    ),
    ("… a falhar", re.compile(r"\s+a\s+falhar\b", re.IGNORECASE)),
    ("tem de ", re.compile(r"\btem\s+de\s+", re.IGNORECASE)),
)


def _violations_in_file(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    bad: list[str] = []
    for i, line in enumerate(text.splitlines(), start=1):
        if _line_is_locale_example(line):
            continue
        for label, rx in PT_PT_MARKERS:
            if rx.search(line):
                rel = path.relative_to(REPO_ROOT)
                bad.append(f"{rel}:{i}: [{label}] {line.strip()[:200]}")
    return bad


class PtBrLocaleGuard(unittest.TestCase):
    def test_pt_br_markdown_avoids_european_portuguese_markers(self) -> None:
        failures: list[str] = []
        for path in _iter_pt_br_markdown_files():
            failures.extend(_violations_in_file(path))
        self.assertEqual(
            failures,
            [],
            "pt-PT-like markers in pt_BR docs — prefer pt-BR (ADR-0011):\n"
            + "\n".join(failures),
        )


if __name__ == "__main__":
    unittest.main()
