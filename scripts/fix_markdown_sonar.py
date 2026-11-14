#!/usr/bin/env python3
# Adopted from DataBoar/data-boar scripts/fix_markdown_sonar.py @ 89725874591259cbaa122a853c1fa0c70bd13a35.
# Data Boar remains canonical; KP does not fork this fixer silently (UMADR adoption stub).
"""
Fix SonarQube markdown issues in project .md files (refactor only; no file removal).

Rules addressed:
- MD007: Unordered list indentation → 0 (remove 2-space indent before list marker)
- MD009: Trailing spaces → 0 or 2 (remove odd trailing spaces)
- MD012: Multiple consecutive blank lines → 1
- MD029: Ordered list prefix → 1/1/1 (all items use "1.") — review diffs; undo by hand when the
  list is a real numbered sequence of steps (data-boar markdown-lint rule).
- MD031: Blank lines around fenced code blocks (before/after ``` or ~~~)
- MD032: Blank lines around lists
- MD034: No bare URLs → wrap in angle brackets (skip inside fenced blocks and inline code)
- MD036: Emphasis used as heading → ## heading (review ADR ratification lines manually)
- MD047: File ends with single newline
- MD060: Table column style "aligned" (pad cells so pipes align with header)

Skips the same paths as ``tests/test_markdown_lint.py`` (AGENTS.md, skills/**, evidence/**,
legacy ADRs 0000–0010). Collection uses ``git ls-files`` when available.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess  # nosec B404 — git ls-files collection only
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
EXCLUDE_DIRS = frozenset(
    {
        ".git",
        "node_modules",
        "__pycache__",
        ".venv",
        "venv",
        ".tox",
        "build",
        "dist",
        "private",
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


def collect_md_files(*, include_private: bool = False) -> list[Path]:
    exclude = EXCLUDE_DIRS
    if include_private:
        exclude = frozenset(p for p in EXCLUDE_DIRS if p != "private")
    out: list[Path] = []
    try:
        proc = subprocess.run(
            ["git", "ls-files", "-z", "*.md", "*.mdc"],
            cwd=REPO_ROOT,
            check=True,
            capture_output=True,
        )  # nosec B603 B607
        for entry in proc.stdout.split(b"\0"):
            if not entry:
                continue
            rel = Path(entry.decode("utf-8", errors="replace"))
            rel_posix = rel.as_posix()
            if any(part in exclude for part in rel.parts):
                continue
            if _markdown_lint_skip_path(rel_posix):
                continue
            out.append(REPO_ROOT / rel)
    except (FileNotFoundError, subprocess.CalledProcessError, OSError):
        for ext in ("*.md", "*.mdc"):
            for path in REPO_ROOT.rglob(ext):
                try:
                    rel = path.relative_to(REPO_ROOT)
                except ValueError:
                    continue
                rel_posix = rel.as_posix()
                if any(part in exclude for part in rel.parts):
                    continue
                if _markdown_lint_skip_path(rel_posix):
                    continue
                out.append(path)
    return sorted(set(out))


def fix_md009(line: str) -> str:
    return line.rstrip()


def fix_md012(text: str) -> str:
    return re.sub(r"\n{3,}", "\n\n", text)


def fix_md047(text: str) -> str:
    text = text.rstrip("\n")
    return text + "\n"


def fix_md007_line(line: str) -> str:
    if line.startswith("  - ") or line.startswith("  * "):
        return line[2:]
    return line


def fix_md029_line(line: str) -> str:
    m = re.match(r"^(\s*)(\d+)\.(\s+)(.*)$", line)
    if not m:
        return line
    return f"{m.group(1)}1.{m.group(3)}{m.group(4)}"


def _is_list_line(stripped: str) -> bool:
    return bool(re.match(r"^([-*]\s|\d+\.\s)", stripped))


def _needs_blank_before_list(out: list[str], is_list: bool) -> bool:
    if not is_list or not out:
        return False
    last = out[-1].strip()
    return bool(last and not _is_list_line(last) and not last.startswith("#"))


def _needs_blank_after_list(lines: list[str], i: int, is_list: bool) -> bool:
    if not is_list or i + 1 >= len(lines):
        return False
    next_stripped = lines[i + 1].strip()
    return bool(next_stripped and not _is_list_line(next_stripped))


def fix_md032(lines: list[str]) -> list[str]:
    if not lines:
        return lines
    out: list[str] = []
    for i, line in enumerate(lines):
        stripped = line.strip()
        is_list = _is_list_line(stripped)
        if _needs_blank_before_list(out, is_list):
            out.append("")
        out.append(line)
        if _needs_blank_after_list(lines, i, is_list):
            out.append("")
    return out


def fix_md036_line(line: str) -> str:
    s = line.strip()
    if not s or len(s) > 100:
        return line
    m = re.match(r"^(\*{1,2})([^*]+)\1\s*$", s)
    if m:
        return "## " + m.group(2).strip()
    return line


def parse_table_rows(lines: list[str], start: int) -> tuple[list[list[str]], int]:
    rows: list[list[str]] = []
    i = start
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if not stripped.startswith("|") or not stripped.endswith("|"):
            break
        cells = [c.strip() for c in stripped.split("|")[1:-1]]
        rows.append(cells)
        i += 1
    return rows, i


def format_table_aligned(rows: list[list[str]]) -> list[str]:
    if not rows:
        return []
    num_cols = max(len(r) for r in rows)
    for r in rows:
        while len(r) < num_cols:
            r.append("")
    widths = [0] * num_cols
    for r in rows:
        for c, cell in enumerate(r):
            if c < num_cols:
                widths[c] = max(widths[c], len(cell))
    out_lines: list[str] = []
    for r in rows:
        padded = [c.ljust(widths[i]) for i, c in enumerate(r)]
        out_lines.append("| " + " | ".join(padded) + " |")
    return out_lines


def fix_md060_tables(text: str) -> str:
    lines = text.splitlines()
    out: list[str] = []
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if stripped.startswith("|") and stripped.endswith("|"):
            rows, j = parse_table_rows(lines, i)
            if rows:
                formatted = format_table_aligned(rows)
                out.extend(formatted)
                i = j
                continue
        out.append(line)
        i += 1
    return "\n".join(out)


_FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")


def _blank_needed_after_fence(lines: list[str], after_index: int) -> bool:
    return after_index + 1 < len(lines) and lines[after_index + 1].strip() != ""


def fix_md031(lines: list[str]) -> list[str]:
    if not lines:
        return lines
    out: list[str] = []
    in_fence = False
    for i, line in enumerate(lines):
        stripped = line.strip()
        is_fence = bool(_FENCE_RE.match(stripped))
        if is_fence:
            if not in_fence and out and out[-1].strip() != "":
                out.append("")
            out.append(line)
            in_fence = not in_fence
            if not in_fence and _blank_needed_after_fence(lines, i):
                out.append("")
            continue
        out.append(line)
    return out


_BARE_URL_RE = re.compile(r"(?<![<\()])(https?://[^\s\]\)\<\>`]+)(?![\]\)\>\`])")


def fix_md034_line(line: str, in_fence: bool) -> str:
    if in_fence or "http" not in line:
        return line
    if "<http" in line or "](http" in line:
        return line

    def repl(m: re.Match[str]) -> str:
        return f"<{m.group(1)}>"

    return _BARE_URL_RE.sub(repl, line)


def fix_md034(text: str) -> str:
    lines = text.splitlines()
    out: list[str] = []
    in_fence = False
    for line in lines:
        if _FENCE_RE.match(line.strip()):
            in_fence = not in_fence
        out.append(fix_md034_line(line, in_fence))
    return "\n".join(out)


def process_file(path: Path, *, apply_md036: bool = True) -> bool:
    raw = path.read_text(encoding="utf-8", errors="replace")
    original = raw

    raw = fix_md012(raw)

    result_lines: list[str] = []
    lines = raw.splitlines()
    for line in lines:
        line = fix_md009(line)
        line = fix_md007_line(line)
        line = fix_md029_line(line)
        if (
            apply_md036
            and re.match(r"^\s*\*+.+\*+\s*$", line)
            and not line.strip().startswith("#")
        ):
            line = fix_md036_line(line)
        result_lines.append(line)

    result_lines = fix_md032(result_lines)
    result_lines = fix_md031(result_lines)

    text = "\n".join(result_lines)
    text = fix_md060_tables(text)
    text = fix_md034(text)
    text = fix_md012(text)
    text = fix_md047(text)

    if text != original:
        path.write_text(text, encoding="utf-8", newline="\n")
        return True
    return False


def _include_private_from_env() -> bool:
    return os.environ.get("INCLUDE_PRIVATE_LINT", "").strip().lower() in (
        "1",
        "true",
        "yes",
    )


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Fix SonarQube-style markdown issues in project .md and .mdc files.",
    )
    parser.add_argument(
        "--include-private",
        action="store_true",
        help="Also process paths under a 'private' directory segment.",
    )
    parser.add_argument(
        "--skip-md036",
        action="store_true",
        help="Do not rewrite standalone emphasis lines (for ADRs fixed by hand).",
    )
    args = parser.parse_args()
    include_private = bool(args.include_private) or _include_private_from_env()
    md_files = collect_md_files(include_private=include_private)
    changed: list[Path] = []
    for path in md_files:
        if process_file(path, apply_md036=not args.skip_md036):
            changed.append(path)
    for p in changed:
        print(p.relative_to(REPO_ROOT))
    if changed:
        print(f"\nUpdated {len(changed)} file(s).")
    else:
        print("No files needed changes.")


if __name__ == "__main__":
    main()
