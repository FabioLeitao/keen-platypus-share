"""The product version is written in several files. They must agree (keen-platypus#314)."""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def _first(rel: str, pattern: str) -> str:
    match = re.search(pattern, (ROOT / rel).read_text(encoding="utf-8"), re.MULTILINE)
    return match.group(1) if match else "(not found)"


def declared_versions() -> dict[str, str]:
    toml = r'^version = "([^"]+)"'
    found = {
        "pywrap/pyproject.toml": _first("pywrap/pyproject.toml", toml),
        "pywrap/src/keen_platypus/__init__.py": _first(
            "pywrap/src/keen_platypus/__init__.py", r'^__version__ = "([^"]+)"'
        ),
        "pywrap/uv.lock": _first(
            "pywrap/uv.lock", r'^name = "keen-platypus"\nversion = "([^"]+)"'
        ),
        "go/kp-code-security/run.go": _first(
            "go/kp-code-security/run.go", r'^const driverVersion = "([^"]+)"'
        ),
    }
    for name in ("CHANGELOG.md", "CHANGELOG.pt_BR.md"):
        found[name] = _first(name, r"^## \[([^\]]+)\]")
    for manifest in sorted((ROOT / "rust").glob("*/Cargo.toml")):
        rel = manifest.relative_to(ROOT).as_posix()
        found[rel] = _first(rel, toml)
        lock = manifest.with_name("Cargo.lock")
        for crate, version in re.findall(
            r'^name = "(kp-[^"]+)"\nversion = "([^"]+)"',
            lock.read_text(encoding="utf-8"),
            re.MULTILINE,
        ):
            found[f"{lock.relative_to(ROOT).as_posix()}:{crate}"] = version
    return found


class ReleaseVersionTest(unittest.TestCase):
    def test_all_declared_versions_agree(self) -> None:
        found = declared_versions()
        expected = found["CHANGELOG.md"]
        self.assertRegex(expected, r"^\d+\.\d+\.\d+$")
        divergent = {rel: v for rel, v in found.items() if v != expected}
        self.assertEqual(divergent, {}, f"expected {expected} everywhere")


if __name__ == "__main__":
    unittest.main()
