"""L1 review manifest against the SDK schema fixture.

The fixture is schema/metadata_manifest.schema.json at data-boar-sdk
commit 7d603857d1d1c328186f10379d18e4deb69949e5. tests/fixtures/sdk/PIN
records that commit and the sha256 of the file.
"""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

import jsonschema

REPO = Path(__file__).resolve().parents[1]
SCHEMA_PATH = REPO / "tests" / "fixtures" / "sdk" / "metadata_manifest.schema.json"
PIN_PATH = REPO / "tests" / "fixtures" / "sdk" / "PIN"
SDK_COMMIT = "7d603857d1d1c328186f10379d18e4deb69949e5"
SCHEMA_SHA256 = "c92b634f81b17d91f423360c35c336ed9faca52f9657aa81e8f491cfe6e11759"
EMIT_SRC = REPO / "fpc" / "tests" / "emit_review_manifest.pas"
EMIT_BIN = REPO / "fpc" / "tests" / "emit_review_manifest"
SCANNERS = REPO / "tests" / "fixtures" / "review-manifest" / "scanners.txt"
SCANNER_JSON = REPO / "tests" / "fixtures" / "review-manifest" / "scanners.json"
SEMGREP = REPO / "tests" / "fixtures" / "review-manifest" / "semgrep.json"
EMPTY = REPO / "tests" / "fixtures" / "review-manifest" / "empty.txt"
CASE_1982 = REPO / "tests" / "fixtures" / "review-manifest" / "data-boar-1982.diff"
SURFACES = (
    "surface_network",
    "surface_auth",
    "surface_crypto",
    "surface_subprocess",
    "surface_deserialization",
)


def _validator() -> jsonschema.Draft202012Validator:
    schema = json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))
    return jsonschema.Draft202012Validator(schema)


def _messages(validator: jsonschema.Draft202012Validator, document: dict) -> list[str]:
    return [err.message for err in validator.iter_errors(document)]


def _ensure_emit_bin() -> None:
    stale = (not EMIT_BIN.is_file()) or (
        EMIT_SRC.stat().st_mtime > EMIT_BIN.stat().st_mtime
    )
    tier0 = REPO / "fpc" / "common" / "kpreviewtier0.pas"
    if EMIT_BIN.is_file() and tier0.stat().st_mtime > EMIT_BIN.stat().st_mtime:
        stale = True
    if not stale:
        return
    subprocess.run(
        [
            "fpc",
            "-Mobjfpc",
            "-Scghi",
            "-O1",
            f"-Fu{REPO / 'fpc' / 'common'}",
            f"-FE{REPO / 'fpc' / 'tests'}",
            str(EMIT_SRC),
        ],
        check=True,
        cwd=REPO / "fpc" / "tests",
        capture_output=True,
        text=True,
    )


def _manifest_from(
    scanner_text: Path,
    semgrep_json: Path | None = None,
    scanner_json: Path | None = None,
    diff: Path | None = None,
) -> dict:
    _ensure_emit_bin()
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "manifest.json"
        cmd = [str(EMIT_BIN), str(scanner_text), str(out)]
        if diff is not None or scanner_json is not None or semgrep_json is not None:
            cmd.append("-" if semgrep_json is None else str(semgrep_json))
        if diff is not None or scanner_json is not None:
            cmd.append("-" if scanner_json is None else str(scanner_json))
        if diff is not None:
            cmd.append(str(diff))
        subprocess.run(cmd, check=True)
        return json.loads(out.read_text(encoding="utf-8"))


def _unified(path: str, added: list[str]) -> str:
    body = "".join(f"+{line}\n" for line in added)
    return (
        f"diff --git a/{path} b/{path}\n"
        "--- /dev/null\n"
        f"+++ b/{path}\n"
        f"@@ -0,0 +1,{len(added)} @@\n"
        f"{body}"
    )


def _document_for_diff(diff_text: str) -> dict:
    with tempfile.TemporaryDirectory() as tmp:
        diff = Path(tmp) / "change.diff"
        diff.write_text(diff_text, encoding="utf-8")
        return _manifest_from(EMPTY, diff=diff)


class ReviewManifestL1(unittest.TestCase):
    def test_pin_matches_the_schema_bytes(self) -> None:
        pin = PIN_PATH.read_text(encoding="utf-8")
        digest = hashlib.sha256(SCHEMA_PATH.read_bytes()).hexdigest()
        self.assertIn(SDK_COMMIT, pin)
        self.assertEqual(digest, SCHEMA_SHA256)
        self.assertIn(digest, pin)

    def test_legacy_manifest_fails_the_four_schema_errors(self) -> None:
        legacy = {
            "kind": "metadata_manifest",
            "plane": "L1",
            "review_context": {"tool": "kp-code-review"},
            "findings": [
                {
                    "finding_id": "KP-REVIEW-SCANNER-SUMMARY",
                    "pattern": "unrecognized",
                    "sensitivity": "low",
                    "location": "kp-code-review",
                    "norm_tag": "review-scanner-bytes:1",
                }
            ],
        }
        messages = "\n".join(_messages(_validator(), legacy))
        self.assertIn("contract_version", messages)
        self.assertIn("review_context", messages)
        self.assertIn("source_type", messages)
        self.assertIn("review-scanner-bytes:1", messages)

    def test_kp_manifest_matches_the_pinned_schema(self) -> None:
        validator = _validator()
        document = _manifest_from(SCANNERS, SEMGREP, SCANNER_JSON)
        self.assertEqual(_messages(validator, document), [])
        by_pattern = {item["pattern"]: item for item in document["findings"]}
        self.assertEqual(by_pattern["SC2086"]["sensitivity"], "medium")
        self.assertEqual(by_pattern["F401"]["source_type"], "ruff")
        self.assertNotIn("sensitivity", by_pattern["F401"])
        self.assertEqual(by_pattern["B602"]["sensitivity"], "low")
        self.assertEqual(by_pattern["B602"]["location"], "sample.py:2")
        self.assertNotIn("sensitivity", by_pattern["B404"])
        self.assertEqual(document["summary"]["bandit_confidence_high"], 2)
        self.assertEqual(document["summary"]["bandit_confidence_medium"], 0)
        self.assertEqual(document["summary"]["bandit_confidence_low"], 0)
        semgrep = by_pattern["insecure-hash-algorithm-md5"]
        self.assertEqual(semgrep["source_type"], "semgrep")
        self.assertEqual(semgrep["sensitivity"], "medium")
        self.assertEqual(semgrep["location"], "sample.py:4")
        self.assertNotIn("subprocess-shell", by_pattern)
        self.assertEqual(by_pattern["generic-api-key"]["source_type"], "gitleaks")
        self.assertNotIn("tools_unparsed", document["summary"])
        summary = document["summary"]
        self.assertEqual(summary["semgrep_confidence_medium"], 1)
        self.assertEqual(summary["semgrep_confidence_high"], 0)
        self.assertEqual(summary["semgrep_confidence_low"], 0)
        self.assertEqual(summary["semgrep_likelihood_low"], 1)
        self.assertEqual(summary["semgrep_likelihood_high"], 0)
        self.assertEqual(summary["semgrep_likelihood_medium"], 0)
        self.assertEqual(summary["semgrep_impact_medium"], 1)
        self.assertEqual(summary["semgrep_impact_high"], 0)
        self.assertEqual(summary["semgrep_impact_low"], 0)
        empty = _manifest_from(EMPTY)
        self.assertEqual(_messages(validator, empty), [])
        self.assertEqual(empty["findings"], [])
        self.assertEqual(empty["summary"]["finding_count"], 0)
        self.assertEqual(empty["summary"]["bandit_confidence_high"], 0)
        self.assertNotIn("tools_unparsed", empty["summary"])

    def test_semgrep_json_absent_marks_unparsed(self) -> None:
        document = _manifest_from(SCANNERS, None, SCANNER_JSON)
        patterns = {item["pattern"] for item in document["findings"]}
        self.assertIn("generic-api-key", patterns)
        self.assertNotIn("insecure-hash-algorithm-md5", patterns)
        self.assertIn("semgrep", document["summary"]["tools_unparsed"])

    def test_semgrep_json_invalid_marks_unparsed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            bad = Path(tmp) / "bad.json"
            bad.write_text("{", encoding="utf-8")
            document = _manifest_from(SCANNERS, bad, SCANNER_JSON)
        patterns = {item["pattern"] for item in document["findings"]}
        self.assertIn("generic-api-key", patterns)
        self.assertNotIn("insecure-hash-algorithm-md5", patterns)
        self.assertIn("semgrep", document["summary"]["tools_unparsed"])

    def test_surface_keys_are_absent_without_a_diff(self) -> None:
        document = _manifest_from(EMPTY)
        self.assertEqual(_messages(_validator(), document), [])
        for name in SURFACES:
            self.assertNotIn(name, document["summary"])
        self.assertNotIn("surface_unexamined_files", document["summary"])

    def test_surface_counts_are_zero_when_the_diff_has_no_signal(self) -> None:
        document = _document_for_diff(_unified("src/client.py", ["value = 1 + 1"]))
        self.assertEqual(_messages(_validator(), document), [])
        for name in SURFACES:
            self.assertEqual(document["summary"][name], 0)
        self.assertEqual(document["summary"]["surface_unexamined_files"], 0)

    def test_uncovered_language_is_counted_not_called_clean(self) -> None:
        go_only = _document_for_diff(_unified("cmd/tool.go", ["fmt.Println(1)"]))
        self.assertEqual(_messages(_validator(), go_only), [])
        for name in SURFACES:
            self.assertEqual(go_only["summary"][name], 0)
        self.assertEqual(go_only["summary"]["surface_unexamined_files"], 1)
        mixed = _unified("src/client.py", ["value = 1 + 1"]) + _unified(
            "cmd/tool.go", ["fmt.Println(1)"]
        )
        mixed_doc = _document_for_diff(mixed)
        self.assertEqual(_messages(_validator(), mixed_doc), [])
        self.assertEqual(mixed_doc["summary"]["surface_unexamined_files"], 1)
        for name in SURFACES:
            self.assertEqual(mixed_doc["summary"][name], 0)

    def test_markdown_paths_are_examined_as_inert(self) -> None:
        for path in ("docs/USAGE.md", "docs/guide.rst"):
            with self.subTest(path=path):
                document = _document_for_diff(_unified(path, ["# heading", "body"]))
                self.assertEqual(_messages(_validator(), document), [])
                self.assertEqual(document["summary"]["surface_unexamined_files"], 0)
                for name in SURFACES:
                    self.assertEqual(document["summary"][name], 0)

    def test_markdown_and_go_only_counts_go_as_unexamined(self) -> None:
        mixed = _unified("docs/USAGE.md", ["# heading", "body"]) + _unified(
            "cmd/tool.go", ["fmt.Println(1)"]
        )
        document = _document_for_diff(mixed)
        self.assertEqual(_messages(_validator(), document), [])
        self.assertEqual(document["summary"]["surface_unexamined_files"], 1)
        for name in SURFACES:
            self.assertEqual(document["summary"][name], 0)

    def test_text_files_still_count_as_unexamined(self) -> None:
        for path in ("requirements.txt", "CMakeLists.txt"):
            with self.subTest(path=path):
                document = _document_for_diff(_unified(path, ["hello"]))
                self.assertEqual(_messages(_validator(), document), [])
                self.assertEqual(document["summary"]["surface_unexamined_files"], 1)
                for name in SURFACES:
                    self.assertEqual(document["summary"][name], 0)

    def test_workflow_yml_still_counts_as_unexamined(self) -> None:
        document = _document_for_diff(
            _unified(".github/workflows/ci.yml", ["name: ci"])
        )
        self.assertEqual(_messages(_validator(), document), [])
        self.assertEqual(document["summary"]["surface_unexamined_files"], 1)
        for name in SURFACES:
            self.assertEqual(document["summary"][name], 0)

    def test_surface_counts_match_the_pinned_schema(self) -> None:
        cases = [
            ("python", "network", "src/client.py", ["import urllib.request"], True),
            (
                "python",
                "network",
                "runpy",
                ["#!/usr/bin/env python", "import urllib.request"],
                True,
            ),
            ("python", "network", "src/client.py", ["value = 1 + 1"], False),
            ("python", "auth", "src/client.py", ['token = "Bearer placeholder"'], True),
            ("python", "auth", "src/client.py", ["value = 1 + 1"], False),
            (
                "python",
                "crypto",
                "src/client.py",
                ["digest = hashlib.sha256(b'x')"],
                True,
            ),
            ("python", "crypto", "src/client.py", ["value = 1 + 1"], False),
            (
                "python",
                "subprocess",
                "src/client.py",
                ['subprocess.run(["true"])'],
                True,
            ),
            ("python", "subprocess", "src/client.py", ["value = 1 + 1"], False),
            (
                "python",
                "deserialization",
                "src/client.py",
                ["pickle.loads(blob)"],
                True,
            ),
            ("python", "deserialization", "src/client.py", ["value = 1 + 1"], False),
            (
                "shell",
                "network",
                "scripts/fetch.sh",
                ["curl https://example.invalid/health"],
                True,
            ),
            ("shell", "network", "scripts/fetch.sh", ["echo hello"], False),
            ("shell", "auth", "scripts/fetch.sh", ["printf '%s' \"$password\""], True),
            ("shell", "auth", "scripts/fetch.sh", ["authorization: Bearer x"], True),
            ("shell", "auth", "scripts/fetch.sh", ["echo hello"], False),
            (
                "shell",
                "crypto",
                "scripts/fetch.sh",
                ["openssl dgst -sha256 file"],
                True,
            ),
            ("shell", "crypto", "scripts/fetch.sh", ["echo hello"], False),
            ("shell", "subprocess", "scripts/fetch.sh", ['eval "$cmd"'], True),
            ("shell", "subprocess", "scripts/fetch.sh", ["echo hello"], False),
            (
                "shell",
                "deserialization",
                "scripts/fetch.sh",
                ["jq -c . payload.json"],
                True,
            ),
            ("shell", "deserialization", "scripts/fetch.sh", ["echo hello"], False),
            ("path", "network", "socket/client.py", ["value = 1 + 1"], True),
            ("path", "auth", "auth/policy.py", ["value = 1 + 1"], True),
            ("path", "crypto", "crypto/box.py", ["value = 1 + 1"], True),
            ("path", "subprocess", "subprocess/wrap.py", ["value = 1 + 1"], True),
            ("path", "deserialization", "pickle/load.py", ["value = 1 + 1"], True),
        ]
        validator = _validator()
        for language, surface, path, lines, expect_hit in cases:
            with self.subTest(language=language, surface=surface, hit=expect_hit):
                document = _document_for_diff(_unified(path, lines))
                self.assertEqual(_messages(validator, document), [])
                summary = document["summary"]
                key = "surface_" + surface
                for name in SURFACES:
                    self.assertIn(name, summary)
                    self.assertIsInstance(summary[name], int)
                self.assertEqual(summary["surface_unexamined_files"], 0)
                if expect_hit:
                    self.assertGreater(summary[key], 0)
                    for name in SURFACES:
                        if name != key:
                            self.assertEqual(summary[name], 0)
                else:
                    for name in SURFACES:
                        self.assertEqual(summary[name], 0)

    def test_sanitized_1982_shape_counts_auth_and_network(self) -> None:
        document = _manifest_from(EMPTY, diff=CASE_1982)
        self.assertEqual(_messages(_validator(), document), [])
        summary = document["summary"]
        self.assertGreater(summary["surface_auth"], 0)
        self.assertGreater(summary["surface_network"], 0)

    def test_surface_counts_files_not_lines(self) -> None:
        one = _document_for_diff(
            _unified("src/client.py", ['token = "Bearer a"', 'token = "Bearer b"'])
        )
        self.assertEqual(one["summary"]["surface_auth"], 1)
        two = _document_for_diff(
            _unified("src/a.py", ['token = "Bearer a"'])
            + _unified("src/b.py", ['token = "Bearer b"'])
        )
        self.assertEqual(two["summary"]["surface_auth"], 2)

    def test_long_diff_stays_within_a_few_seconds(self) -> None:
        lines = ["value = 1"] * 20000
        lines.append('token = "Bearer placeholder"')
        started = time.monotonic()
        document = _document_for_diff(_unified("src/client.py", lines))
        elapsed = time.monotonic() - started
        self.assertLess(elapsed, 5)
        self.assertEqual(document["summary"]["surface_auth"], 1)

    def test_invalid_surface_table_omits_the_keys(self) -> None:
        broken = [
            {
                "surfaces": [
                    "network",
                    "auth",
                    "crypto",
                    "subprocess",
                    "deserialization",
                ],
                "languages": [{"id": "python", "path": "\\.py$"}],
                "signals": [
                    {
                        "surface": "network",
                        "language": "python",
                        "line": "(",
                    }
                ],
            },
            {
                "surfaces": [
                    "network",
                    "auth",
                    "crypto",
                    "subprocess",
                    "deserialization",
                ],
                "languages": [{"id": "python", "path": "\\.py$"}],
                "signals": [
                    {
                        "surface": "netwrok",
                        "language": "python",
                        "line": "requests",
                    }
                ],
            },
        ]
        for table in broken:
            with self.subTest(surface=table["signals"][0]["surface"]):
                with tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    (root / "skills").mkdir()
                    dest = root / "templates" / "kp-review-tier0"
                    dest.mkdir(parents=True)
                    (dest / "pr-surfaces.json").write_text(
                        json.dumps(table), encoding="utf-8"
                    )
                    diff = root / "change.diff"
                    diff.write_text(
                        _unified("src/client.py", ["import urllib.request"]),
                        encoding="utf-8",
                    )
                    out = root / "manifest.json"
                    env = os.environ.copy()
                    env["KP_ROOT"] = str(root)
                    _ensure_emit_bin()
                    result = subprocess.run(
                        [str(EMIT_BIN), str(EMPTY), str(out), "-", "-", str(diff)],
                        check=False,
                        capture_output=True,
                        text=True,
                        env=env,
                    )
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn("tabela invalida", result.stderr)
                    document = json.loads(out.read_text(encoding="utf-8"))
                self.assertEqual(_messages(_validator(), document), [])
                for name in SURFACES:
                    self.assertNotIn(name, document["summary"])
                self.assertNotIn("surface_unexamined_files", document["summary"])


if __name__ == "__main__":
    unittest.main()
