"""Guard: in-scope Markdown links to README index files must resolve to real heading anchors."""

from __future__ import annotations

import re
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]

INDEX_README_RELPATHS = frozenset(
    {
        "README.md",
        "README.pt_BR.md",
        "docs/README.md",
        "docs/README.pt_BR.md",
    }
)

MARKDOWN_LINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
HEADING_LINE_RE = re.compile(r"^(#{1,6})\s+(.*)$")

SKIP_DOC_PARTS = frozenset({"plans", "evidence", "adr"})


def github_heading_slug(title: str) -> str:
    """GitHub-compatible slug for a heading title (rendered text, no # markers)."""
    text = re.sub(r"[*_`]", "", title.strip()).lower()
    out: list[str] = []
    for ch in text:
        if ch.isalnum() or ch in "-":
            out.append(ch)
        elif ch.isspace():
            out.append(" ")
    collapsed = re.sub(r"\s+", "-", "".join(out).strip())
    return re.sub(r"-+", "-", collapsed)


def collect_heading_slugs(markdown: str) -> set[str]:
    """All anchor ids GitHub would assign to headings in markdown."""
    seen: dict[str, int] = {}
    slugs: set[str] = set()
    for line in markdown.splitlines():
        m = HEADING_LINE_RE.match(line)
        if not m:
            continue
        base = github_heading_slug(m.group(2))
        if not base:
            continue
        if base not in seen:
            seen[base] = 0
            slugs.add(base)
        else:
            seen[base] += 1
            slugs.add(f"{base}-{seen[base]}")
    return slugs


def _should_scan_markdown(path: Path, repo_root: Path) -> bool:
    rel = path.relative_to(repo_root)
    parts = rel.parts
    if rel.name == "AGENTS.md":
        return False
    if "skills" in parts and rel.name == "SKILL.md":
        return False
    if parts and parts[0] == "docs" and len(parts) >= 2 and parts[1] in SKIP_DOC_PARTS:
        return False
    if rel.name in ("README.md", "README.pt_BR.md") and len(parts) == 1:
        return True
    if parts and parts[0] == "docs" and rel.suffix == ".md":
        return True
    return False


def iter_scanned_markdown_files(repo_root: Path) -> list[Path]:
    paths: list[Path] = []
    for name in ("README.md", "README.pt_BR.md"):
        p = repo_root / name
        if p.is_file():
            paths.append(p)
    docs = repo_root / "docs"
    if docs.is_dir():
        for p in sorted(docs.rglob("*.md")):
            if _should_scan_markdown(p, repo_root):
                paths.append(p)
    return paths


def resolve_index_readme(
    citing: Path, link_target: str, repo_root: Path
) -> tuple[Path | None, str | None]:
    """If link_target points at a README index file, return (resolved path, fragment)."""
    target = link_target.strip()
    if not target or target.startswith(("http://", "https://", "mailto:")):
        return None, None
    if "#" not in target:
        return None, None
    path_part, fragment = target.split("#", 1)
    if not fragment:
        return None, None
    path_part = path_part.split("?")[0].strip()
    if not path_part:
        return None, None
    resolved = (citing.parent / path_part).resolve()
    try:
        rel = resolved.relative_to(repo_root).as_posix()
    except ValueError:
        return None, None
    if rel not in INDEX_README_RELPATHS:
        return None, None
    return resolved, fragment


def collect_readme_anchor_errors(repo_root: Path) -> list[str]:
    errors: list[str] = []
    slug_cache: dict[Path, set[str]] = {}
    for citing in iter_scanned_markdown_files(repo_root):
        rel_citing = citing.relative_to(repo_root).as_posix()
        try:
            body = citing.read_text(encoding="utf-8")
        except OSError as exc:
            errors.append(f"{rel_citing}: cannot read: {exc}")
            continue
        for match in MARKDOWN_LINK_RE.finditer(body):
            link_target = match.group(1)
            resolved, fragment = resolve_index_readme(citing, link_target, repo_root)
            if resolved is None or fragment is None:
                continue
            if resolved not in slug_cache:
                slug_cache[resolved] = collect_heading_slugs(
                    resolved.read_text(encoding="utf-8")
                )
            if fragment not in slug_cache[resolved]:
                errors.append(
                    f"{rel_citing}: README anchor #{fragment} not found in "
                    f"{resolved.relative_to(repo_root).as_posix()}"
                )
    return errors


class ReadmeAnchorSlugTests(unittest.TestCase):
    def test_github_slug_plans_and_pmo_english(self) -> None:
        self.assertEqual(
            github_heading_slug("Plans and PMO (English only)"),
            "plans-and-pmo-english-only",
        )

    def test_github_slug_planos_e_pmo_pt_br(self) -> None:
        self.assertEqual(
            github_heading_slug("Planos e PMO (somente em inglês)"),
            "planos-e-pmo-somente-em-inglês",
        )

    def test_duplicate_heading_slugs(self) -> None:
        md = "## Foo\n\n## Foo\n\n## Foo\n"
        slugs = collect_heading_slugs(md)
        self.assertEqual(slugs, {"foo", "foo-1", "foo-2"})


class ReadmeAnchorLinkGuard(unittest.TestCase):
    def test_readme_index_anchor_links_resolve(self) -> None:
        errors = collect_readme_anchor_errors(REPO_ROOT)
        self.assertEqual(errors, [], "\n".join(errors))

    def test_mutation_broken_anchor_is_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            readme = root / "docs" / "README.md"
            readme.parent.mkdir(parents=True)
            readme.write_text("## Plans and PMO (English only)\n", encoding="utf-8")
            citing = root / "docs" / "USAGE.md"
            citing.write_text(
                "See [index](README.md#plans-and-pmo-english-wrong).\n",
                encoding="utf-8",
            )
            errors = collect_readme_anchor_errors(root)
            self.assertTrue(
                any("plans-and-pmo-english-wrong" in e for e in errors),
                errors,
            )


if __name__ == "__main__":
    unittest.main()
