# Adopted from DataBoar/data-boar tests/test_markdown_lint.py @ 89725874591259cbaa122a853c1fa0c70bd13a35.
# Data Boar remains canonical; KP does not fork these rules silently (UMADR adoption stub).
"""
Markdown lint tests aligned with SonarQube / markdownlint rules.

Checks project .md and .mdc files for:
- MD009: No trailing spaces at end of line
- MD012: No multiple consecutive blank lines (max 1)
- MD024: No duplicate heading text in the same file (sibling headings)
- MD036: No emphasis-only line used as a heading (use ## instead of **Bold**)
- MD051: Link fragments (anchors) use valid format: no spaces, safe characters
- MD060: Fenced code blocks use consistent marker (all ``` or all ~~~)
- MD031: Blanks around fences (blank line before/after fenced code blocks)
- MD034: No bare URLs (wrap in angle brackets or use [text](url); skip inside code blocks)

Dropped vs data-boar: **FRONTMATTER01** (needs PyYAML; KP frontmatter lives only under
``skills/**/SKILL.md``, which is excluded below).

Exclusions (path relative to repo root; not linted):
- ``AGENTS.md`` and everything under ``skills/`` — runtime-loaded; formatting edits change
  ``SKILL.md`` hashes and break ``skills.lock`` on other machines (ADR-0007).
- ``docs/plans/evidence/**`` — recorded evidence, kept verbatim.
- ``docs/adr/ADR-0000`` through ``docs/adr/ADR-0010`` — Accepted or legacy ADRs change only
  by amendment.

Collection uses **git-tracked** ``*.md`` / ``*.mdc`` (``git ls-files``) so local equals CI;
filesystem ``rglob`` is a fallback only when git is unavailable. There is **no MD013**
(line-length) rule.
"""

from __future__ import annotations

import re
import subprocess
import unittest
from pathlib import Path


def _project_root() -> Path:
    return Path(__file__).resolve().parent.parent


def _collect_md_files_via_rglob(root: Path, exclude_dirs: frozenset[str]) -> list[Path]:
    out: list[Path] = []
    for ext in ("*.md", "*.mdc"):
        for path in root.rglob(ext):
            try:
                rel = path.relative_to(root)
            except ValueError:
                continue
            if any(part in exclude_dirs for part in rel.parts):
                continue
            out.append(path)
    return out


def _collect_md_files(root: Path, exclude_dirs: frozenset[str]) -> list[Path]:
    out: list[Path] = []
    try:
        proc = subprocess.run(
            ["git", "ls-files", "-z", "*.md", "*.mdc"],
            cwd=root,
            check=True,
            capture_output=True,
        )
        for entry in proc.stdout.split(b"\0"):
            if not entry:
                continue
            rel = Path(entry.decode("utf-8", errors="replace"))
            if any(part in exclude_dirs for part in rel.parts):
                continue
            out.append(root / rel)
    except (FileNotFoundError, subprocess.CalledProcessError, OSError):
        out = _collect_md_files_via_rglob(root, exclude_dirs)
    return sorted(set(out))


MARKDOWN_LINT_EXCLUDE_DIRS = frozenset(
    {
        ".git",
        "node_modules",
        "__pycache__",
        ".venv",
        "venv",
        ".tox",
        "build",
        "dist",
    }
)

_ADR_LEGACY_RE = re.compile(r"^docs/adr/ADR-(\d{4})-.*\.md$")


def _markdown_lint_skip_path(rel_posix: str) -> bool:
    if rel_posix == "AGENTS.md":
        return True
    if "skills" in Path(rel_posix).parts:
        return True
    if rel_posix.startswith("docs/plans/evidence/"):
        return True
    m = _ADR_LEGACY_RE.match(rel_posix)
    if m and int(m.group(1)) <= 10:
        return True
    return False


def _read_md(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def _check_md009(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    for i, line in enumerate(text.splitlines(), start=1):
        if line.endswith(" ") or line.endswith("\t"):
            violations.append((i, "MD009: trailing spaces"))
    return violations


def _check_md012(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    lines = text.splitlines()
    blank_count = 0
    for i, line in enumerate(lines, start=1):
        if line.strip() == "":
            blank_count += 1
            if blank_count >= 2:
                violations.append((i, "MD012: multiple consecutive blank lines"))
        else:
            blank_count = 0
    return violations


def _check_md024(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    heading_re = re.compile(r"^#{1,6}\s+(.+)$")
    seen: dict[str, int] = {}
    in_fence = False
    fence_char = ""
    for i, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            if not in_fence:
                in_fence = True
                fence_char = stripped[:3]
            elif stripped.startswith(fence_char):
                in_fence = False
            continue
        if in_fence:
            continue
        m = heading_re.match(stripped)
        if not m:
            continue
        content = m.group(1).strip()
        normalized = content.lower()
        if normalized in seen:
            violations.append(
                (
                    i,
                    f"MD024: duplicate heading (same as line {seen[normalized]}): {content!r}",
                )
            )
        else:
            seen[normalized] = i
    return violations


def _is_standalone_emphasis_heading(
    lines: list[str], idx: int, emphasis_only_re: re.Pattern[str]
) -> bool:
    s = lines[idx].strip()
    if not s or len(s) > 80 or not emphasis_only_re.match(s):
        return False
    before = lines[idx - 1].strip() if idx >= 1 else ""
    after = lines[idx + 1].strip() if idx + 1 < len(lines) else ""
    return (idx == 0 or not before) and (idx >= len(lines) - 1 or not after)


def _check_md036(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    emphasis_only_re = re.compile(
        r"^\s*(\*\*[^*]+\*\*|__[^_]+__|\*[^*]+\*|_[^_]+_)\s*\.?\s*$"
    )
    lines = text.splitlines()
    for i, line in enumerate(lines):
        s = line.strip()
        if not s or ":" in s or "|" in line:
            continue
        if (
            s.startswith(">")
            or re.match(r"^[\s]*[-*+]\s", line)
            or re.match(r"^[\s]*\d+\.\s", line)
        ):
            continue
        if _is_standalone_emphasis_heading(lines, i, emphasis_only_re):
            violations.append(
                (i + 1, "MD036: emphasis used instead of heading (use ## instead)")
            )
    return violations


def _check_md051(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    link_re = re.compile(r"\[([^\]]*)\]\(([^)]+)\)")
    for i, line in enumerate(text.splitlines(), start=1):
        for _label, target in link_re.findall(line):
            target = target.strip()
            if "#" not in target:
                continue
            _path, _, fragment = target.partition("#")
            if not fragment:
                continue
            if " " in fragment or "\t" in fragment:
                violations.append(
                    (i, f"MD051: link fragment contains spaces: {fragment!r}")
                )
                break
    return violations


def _check_md060(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    fence_re = re.compile(r"^(\s*)(`{3,}|~{3,})\s*(\S*)\s*$")
    fences: set[str] = set()
    for line in text.splitlines():
        m = fence_re.match(line)
        if not m:
            continue
        fences.add(m.group(2)[0])
    if len(fences) > 1:
        violations.append(
            (1, "MD060: use consistent fenced code block markers (all ``` or all ~~~)")
        )
    return violations


def _md031_violation_at(
    lines: list[str], idx: int, in_fence: bool
) -> tuple[int, str] | None:
    if not in_fence:
        if idx > 0 and lines[idx - 1].strip() != "":
            return (idx + 1, "MD031: blank line required before fenced code block")
    else:
        if idx + 1 < len(lines) and lines[idx + 1].strip() != "":
            return (idx + 1, "MD031: blank line required after fenced code block")
    return None


def _check_md031(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    lines = text.splitlines()
    fence_re = re.compile(r"^\s*(`{3,}|~{3,})")
    in_fence = False
    for i, line in enumerate(lines):
        if not fence_re.match(line.strip()):
            continue
        v = _md031_violation_at(lines, i, in_fence)
        if v:
            violations.append(v)
        in_fence = not in_fence
    return violations


def _check_md034(text: str) -> list[tuple[int, str]]:
    violations: list[tuple[int, str]] = []
    lines = text.splitlines()
    in_fence = False
    fence_re = re.compile(r"^\s*(`{3,}|~{3,})")
    for i, line in enumerate(lines):
        if fence_re.match(line.strip()):
            in_fence = not in_fence
            continue
        if in_fence or ("http://" not in line and "https://" not in line):
            continue
        if "<http" in line or "](http" in line:
            continue
        if re.search(r"`[^`]*https?://[^`]*`", line):
            continue
        violations.append(
            (i + 1, "MD034: bare URL used (wrap in <...> or [text](url))")
        )
    return violations


def _lint_one(path: Path) -> list[tuple[int, str]]:
    text = _read_md(path)
    out: list[tuple[int, str]] = []
    out.extend(_check_md009(text))
    out.extend(_check_md012(text))
    out.extend(_check_md024(text))
    out.extend(_check_md036(text))
    out.extend(_check_md051(text))
    out.extend(_check_md060(text))
    out.extend(_check_md031(text))
    out.extend(_check_md034(text))
    return out


def collect_lint_violations(root: Path | None = None) -> list[tuple[Path, int, str]]:
    """Return all violations for in-scope tracked markdown (for reports and the gate test)."""
    root = root or _project_root()
    md_files = _collect_md_files(root, MARKDOWN_LINT_EXCLUDE_DIRS)
    all_violations: list[tuple[Path, int, str]] = []
    for path in md_files:
        rel = path.relative_to(root).as_posix()
        if _markdown_lint_skip_path(rel):
            continue
        for line_no, msg in _lint_one(path):
            all_violations.append((path, line_no, msg))
    return sorted(all_violations, key=lambda x: (str(x[0]), x[1]))


class TestMarkdownLint(unittest.TestCase):
    def test_markdown_lint_no_violations(self) -> None:
        all_violations = collect_lint_violations()
        lines = []
        root = _project_root()
        for path, line_no, msg in all_violations:
            rel = path.relative_to(root)
            lines.append(f"  {rel}:{line_no} {msg}")
        self.assertFalse(
            all_violations,
            "Markdown lint violations:\n" + "\n".join(lines),
        )


if __name__ == "__main__":
    unittest.main()
