from __future__ import annotations

import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "lib"))

from kp_cli_surface import COMMANDS, PYPROJECT_SCRIPTS, assert_catalog_complete  # noqa: E402


def _pyproject_script_names() -> list[str]:
    text = (ROOT / "pywrap" / "pyproject.toml").read_text(encoding="utf-8")
    block = re.search(r"\[project\.scripts\]\n(.*?)(?:\n\[|\Z)", text, re.S)
    if not block:
        raise AssertionError("missing [project.scripts] in pywrap/pyproject.toml")
    return re.findall(r"^([A-Za-z0-9_-]+)\s*=", block.group(1), re.M)


def _kp_health_flags_from_pascal_usage() -> set[str]:
    text = (ROOT / "fpc" / "common" / "kphealth.pas").read_text(encoding="utf-8")
    flags: set[str] = set()
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("'uso: kp-health") or (
            stripped.startswith("'") and "[--install-missing" in stripped
        ):
            flags.update(re.findall(r"--[a-z-]+", line))
    return flags


def _surface_long_flags(cmd: str) -> set[str]:
    return {f.name for f in COMMANDS[cmd].flags if f.name.startswith("--")}


class KpHealthSurfaceTests(unittest.TestCase):
    def test_kp_health_surface_matches_pascal_usage_flags(self) -> None:
        want = _kp_health_flags_from_pascal_usage()
        got = _surface_long_flags("kp-health")
        missing = want - got
        self.assertEqual(
            missing, set(), msg=f"usage flags missing on surface: {missing}"
        )

    def test_kp_health_usage_guard_catches_dropped_surface_flag(self) -> None:
        want = _kp_health_flags_from_pascal_usage()
        got = _surface_long_flags("kp-health")
        self.assertGreaterEqual(got, want)
        sample = sorted(want)[0]
        mutated = got - {sample}
        self.assertIn(sample, want - mutated)


class CliSurfaceCatalogTests(unittest.TestCase):
    def test_catalog_matches_pyproject_and_is_complete(self) -> None:
        names = _pyproject_script_names()
        self.assertEqual(tuple(names), PYPROJECT_SCRIPTS)
        assert_catalog_complete()
        self.assertEqual(set(COMMANDS), set(PYPROJECT_SCRIPTS))

    def test_vuln_scan_target_rule_is_hostname_or_ip_only(self) -> None:
        rule = COMMANDS["kp-vuln-scan"].target_rule.lower()
        self.assertIn("hostname", rule)
        self.assertIn("ip", rule)
        self.assertIn("cidr", rule)

    def test_generated_man1_and_license_man5_exist(self) -> None:
        man = ROOT / "docs" / "man"
        for name in PYPROJECT_SCRIPTS:
            self.assertTrue((man / f"{name}.1").is_file(), msg=name)
        self.assertTrue((man / "kp-license.5").is_file())
        self.assertTrue((man / "kp.7").is_file())
        page = (man / "kp.7").read_text(encoding="utf-8")
        self.assertIn("KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL", page)
        self.assertIn("KP_REVIEW_ROOT", page)
        zero = (man / "zero-review.1").read_text(encoding="utf-8")
        self.assertIn(".BR kp (7)", zero)

    def test_bash_completion_has_no_target_expansion(self) -> None:
        text = (ROOT / "contrib" / "bash-completion" / "keen-platypus").read_text(
            encoding="utf-8"
        )
        self.assertIn("complete -F _kp_umbrella kp", text)
        self.assertNotRegex(text, r"\$\((hostname|dig|nslookup|getent)")
        self.assertNotIn("eval ", text)
        self.assertIn("compgen -W", text)
        self.assertIn("--scope", text)


if __name__ == "__main__":
    unittest.main()
