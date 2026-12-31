from __future__ import annotations

import hashlib
import io
import json
import os
import stat
import subprocess
import sys
import unittest
from contextlib import redirect_stderr
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))

import keen_platypus.dispatch as dispatch_mod  # noqa: E402
from keen_platypus.dispatch import (  # noqa: E402
    _stamp_entry_for_binary,
    dispatch,
    find_repo_binary,
    platform_tag,
    repo_root_from,
    resolve_binary,
    run_binary,
)


class PlatformTagTests(unittest.TestCase):
    def test_linux_amd64(self) -> None:
        self.assertEqual(platform_tag("Linux", "x86_64"), "linux-amd64")

    def test_windows_amd64(self) -> None:
        self.assertEqual(platform_tag("Windows", "AMD64"), "windows-amd64")

    def test_darwin_arm64(self) -> None:
        self.assertEqual(platform_tag("Darwin", "arm64"), "darwin-arm64")

    def test_freebsd_amd64(self) -> None:
        self.assertEqual(platform_tag("FreeBSD", "amd64"), "freebsd-amd64")

    def test_solaris_amd64(self) -> None:
        self.assertEqual(platform_tag("SunOS", "x86_64"), "solaris-amd64")

    def test_unknown_os(self) -> None:
        self.assertIsNone(platform_tag("Plan9", "x86_64"))


class OtelWrapStdoutTests(unittest.TestCase):
    def test_otel_wrap_keeps_child_stdout_free_of_export_banner(self) -> None:
        repo = repo_root_from(Path(__file__).resolve())
        if repo is None:
            self.skipTest("not in a repo checkout")
        otel = find_repo_binary("kp-otel", repo)
        if otel is None:
            self.skipTest("kp-otel native binary not built")
        child = repo / "go" / "kp-recon" / "kp-recon"
        if not child.is_file():
            self.skipTest("kp-recon binary not built")
        env = os.environ.copy()
        # Closed port: this host may already have a collector on 4318, and CI
        # does not. The failure aviso has to show up on a pipe either way.
        env["OTEL_EXPORTER_OTLP_ENDPOINT"] = "http://127.0.0.1:9"
        env.pop("KP_RUN_NO_OTEL", None)
        proc = subprocess.run(
            [str(otel), "--stage", "kp-recon-test", "--", str(child), "--help"],
            capture_output=True,
            text=True,
            env=env,
            check=False,
        )
        # Piped stderr (this subprocess, bats, CI) is not a tty. Export failure
        # must still be on stderr; stdout stays the wrapped command's stream.
        self.assertNotIn("kp-otel:", proc.stdout)
        self.assertIn("export OTLP FALHOU", proc.stderr)


class OtelBinEnvTests(unittest.TestCase):
    """#457: KP_OTEL_BIN is absent, or an absolute path to an executable file."""

    def setUp(self) -> None:
        import tempfile

        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name).resolve()
        self.log = self.root / "ran"
        for name in ("tool", "bin/kp-otel", "fallback/kp-otel"):
            self._script(name, 0o755)
        self._script("plain-otel", 0o644)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(self.root)

    def _script(self, rel: str, mode: int) -> None:
        path = self.root / rel
        path.parent.mkdir(exist_ok=True)
        path.write_text(f'#!/bin/sh\necho {rel} >> "{self.log}"\n', encoding="utf-8")
        path.chmod(mode)

    def _run(self, value: str, **extra: str) -> tuple[int, str, str]:
        err = io.StringIO()
        candidates = {"kp-otel": ("fallback/kp-otel",)}
        with (
            patch.dict(os.environ, {"KP_OTEL_BIN": value, **extra}),
            patch.dict(dispatch_mod._REPO_CANDIDATES, candidates),
            redirect_stderr(err),
        ):
            if "KP_RUN_NO_OTEL" not in extra:
                os.environ.pop("KP_RUN_NO_OTEL", None)
            code = run_binary(self.root / "tool", [], "kp-recon", self.root)
        ran = self.log.read_text(encoding="utf-8") if self.log.exists() else ""
        return code, ran, err.getvalue()

    def test_relative_is_refused_and_nothing_runs(self) -> None:
        for value in ("bin/kp-otel", "./bin/kp-otel", "kp-otel", "missing/kp-otel"):
            with self.subTest(value=value):
                code, ran, err = self._run(value)
                self.assertEqual((2, ""), (code, ran))
                self.assertIn("KP_OTEL_BIN deve ser um caminho absoluto", err)

    def test_relative_is_refused_with_telemetry_off(self) -> None:
        code, ran, err = self._run("bin/kp-otel", KP_RUN_NO_OTEL="1")
        self.assertEqual((2, ""), (code, ran))
        self.assertIn("KP_OTEL_BIN", err)

    def test_absolute_not_executable_is_refused(self) -> None:
        for name in ("plain-otel", "missing", "bin"):
            with self.subTest(name=name):
                code, ran, err = self._run(str(self.root / name))
                self.assertEqual((2, ""), (code, ran))
                self.assertIn("KP_OTEL_BIN", err)

    def test_absolute_executable_is_used(self) -> None:
        code, ran, _ = self._run(str(self.root / "bin" / "kp-otel"))
        self.assertEqual((0, "bin/kp-otel\n"), (code, ran))

    def test_blank_falls_back_to_the_repo_binary(self) -> None:
        code, ran, _ = self._run("  ")
        self.assertEqual((0, "fallback/kp-otel\n"), (code, ran))


class NativeBinEnvTests(unittest.TestCase):
    """#457: KP_NATIVE_BIN is absent, or an absolute path to an executable file."""

    def setUp(self) -> None:
        import tempfile

        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        self.root = Path(td.name).resolve()
        self.log = self.root / "ran"
        (self.root / "go" / "kp-recon").mkdir(parents=True)
        (self.root / "go" / "kp-recon" / "go.mod").write_text("module x\n")
        for rel, mode in (
            ("go/kp-recon/kp-recon", 0o755),
            ("custom", 0o755),
            ("plain", 0o644),
        ):
            path = self.root / rel
            path.write_text(f'#!/bin/sh\necho {rel} >> "{self.log}"\n')
            path.chmod(mode)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(self.root)

    def _dispatch(self, value: str) -> tuple[int, str, str]:
        err = io.StringIO()
        env = {"KP_NATIVE_BIN": value, "KP_RUN_NO_OTEL": "1", "KP_OTEL_BIN": ""}
        with patch.dict(os.environ, env), redirect_stderr(err):
            code = dispatch("kp-recon", [], argv0=str(self.root / "bin" / "kp-recon"))
        ran = self.log.read_text() if self.log.exists() else ""
        return code, ran, err.getvalue()

    def test_invalid_is_refused_without_fallback(self) -> None:
        absolute = [str(self.root / n) for n in ("plain", "missing", "go")]
        for value in ("go/kp-recon/kp-recon", "custom", "missing", *absolute):
            with self.subTest(value=value):
                code, ran, err = self._dispatch(value)
                self.assertEqual((2, ""), (code, ran))
                self.assertIn("KP_NATIVE_BIN", err)

    def test_absolute_executable_is_used(self) -> None:
        code, ran, _ = self._dispatch(str(self.root / "custom"))
        self.assertEqual((0, "custom\n"), (code, ran))

    def test_blank_uses_the_checkout_candidate(self) -> None:
        code, ran, _ = self._dispatch(" ")
        self.assertEqual((0, "go/kp-recon/kp-recon\n"), (code, ran))


class RepoBinaryTests(unittest.TestCase):
    def test_finds_executable_and_propagates_exit(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            target = root / "go" / "kp-recon"
            target.mkdir(parents=True)
            bin_path = target / "kp-recon"
            if os.name == "nt":
                bin_path = target / "kp-recon.bat"
                bin_path.write_text("@echo off\r\nexit /b 3\r\n", encoding="utf-8")
                found = find_repo_binary("kp-recon", root)
                self.assertIsNone(found)
                return
            bin_path.write_text("#!/bin/sh\nexit 3\n", encoding="utf-8")
            bin_path.chmod(stat.S_IRWXU)
            found = find_repo_binary("kp-recon", root)
            self.assertEqual(found, bin_path)
            self.assertEqual(run_binary(bin_path, [], "kp-recon", root), 3)

    def test_missing_is_none(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            self.assertIsNone(find_repo_binary("kp-recon", Path(td)))


class ResolveBinaryTests(unittest.TestCase):
    def test_no_cwd_fallback_when_argv0_outside_repo(self) -> None:
        import tempfile

        repo = repo_root_from(Path(__file__).resolve())
        self.assertIsNotNone(repo)
        old_cwd = Path.cwd()
        try:
            os.chdir(repo)
            with tempfile.TemporaryDirectory(dir="/tmp") as outside:
                argv0 = Path(outside) / "kp-health"
                argv0.write_text("", encoding="utf-8")
                found = resolve_binary("kp-health", argv0=argv0)
                self.assertIsNone(
                    found,
                    "must not resolve via CWD when argv0 is outside the repo",
                )
        finally:
            os.chdir(old_cwd)


class StampEntryLookupTests(unittest.TestCase):
    def test_matches_by_tool_name_when_stamp_path_differs(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            release = root / "rust/kp-otel/target/release/kp-otel"
            release.parent.mkdir(parents=True)
            release.write_text("bin", encoding="utf-8")
            stamp = {
                "binaries": [
                    {
                        "name": "kp-otel",
                        "path": "rust/kp-otel/target/x86_64-unknown-linux-musl/release/kp-otel",
                        "sha256": "x",
                        "sources": ["rust/kp-otel"],
                    }
                ]
            }
            entry = _stamp_entry_for_binary(root, release, stamp, "kp-otel")
            self.assertIsNotNone(entry)
            self.assertEqual("kp-otel", entry["name"])

    def test_matches_normalized_rust_release_vs_musl_path(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            release = root / "rust/kp-otel/target/release/kp-otel"
            release.parent.mkdir(parents=True)
            release.write_text("bin", encoding="utf-8")
            stamp = {
                "binaries": [
                    {
                        "name": "other-name",
                        "path": "rust/kp-otel/target/x86_64-unknown-linux-musl/release/kp-otel",
                        "sha256": "x",
                        "sources": ["rust/kp-otel"],
                    }
                ]
            }
            entry = _stamp_entry_for_binary(root, release, stamp, "kp-notify")
            self.assertIsNotNone(entry)

    def test_matches_exe_suffix_on_disk_vs_stamp_path(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            exe = root / "go/kp-recon/kp-recon.exe"
            exe.parent.mkdir(parents=True)
            exe.write_text("bin", encoding="utf-8")
            stamp = {
                "binaries": [
                    {
                        "name": "kp-recon",
                        "path": "go/kp-recon/kp-recon",
                        "sha256": "x",
                        "sources": ["go"],
                    }
                ]
            }
            entry = _stamp_entry_for_binary(root, exe, stamp, "kp-recon")
            self.assertIsNotNone(entry)


class StaleNativeWarnTests(unittest.TestCase):
    def setUp(self) -> None:
        dispatch_mod._STALE_WARN_EMITTED = False

    def _mini_checkout(self, tmp: Path) -> str:
        recon_dir = tmp / "go" / "kp-recon"
        recon_dir.mkdir(parents=True)
        (tmp / "bin").mkdir()
        (recon_dir / "go.mod").write_text("module kp.stale.test\n", encoding="utf-8")
        native = recon_dir / "kp-recon"
        native.write_text("#!/bin/sh\nexit 3\n", encoding="utf-8")
        native.chmod(stat.S_IRWXU)
        shim = tmp / "bin" / "kp-recon"
        shim.write_text("#!/bin/sh\n", encoding="utf-8")
        shim.chmod(stat.S_IRWXU)
        subprocess.run(["git", "init", "-q"], cwd=tmp, check=True)
        subprocess.run(
            ["git", "config", "user.email", "stale@test"],
            cwd=tmp,
            check=True,
        )
        subprocess.run(["git", "config", "user.name", "stale"], cwd=tmp, check=True)
        subprocess.run(["git", "add", "-A"], cwd=tmp, check=True)
        subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=tmp, check=True)
        return subprocess.check_output(
            ["git", "-C", str(tmp), "rev-parse", "HEAD"], text=True
        ).strip()

    def _write_stamp(self, tmp: Path, commit: str) -> None:
        native = tmp / "go" / "kp-recon" / "kp-recon"
        digest = hashlib.sha256(native.read_bytes()).hexdigest()
        payload = {
            "commit": commit,
            "dirty": False,
            "binaries": [
                {
                    "name": "kp-recon",
                    "path": "go/kp-recon/kp-recon",
                    "sha256": digest,
                    "sources": ["go"],
                }
            ],
        }
        (tmp / "bin" / ".kp-build-stamp").write_text(
            json.dumps(payload), encoding="utf-8"
        )

    def test_warns_when_sources_changed_since_stamp(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base = self._mini_checkout(root)
            self._write_stamp(root, base)
            (root / "go" / "kp-recon" / "main.go").write_text(
                "package main\n", encoding="utf-8"
            )
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "commit", "-q", "-m", "go change"],
                check=True,
            )
            err = io.StringIO()
            with redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(root / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertIn("kp: aviso:", err.getvalue())
            self.assertIn("kp-recon", err.getvalue())

    def test_silent_when_stamp_matches_head_sources(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base = self._mini_checkout(root)
            self._write_stamp(root, base)
            err = io.StringIO()
            with patch.dict(os.environ, {"KP_RUN_NO_OTEL": "1"}), redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(root / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertEqual("", err.getvalue())

    def test_silent_for_go_test_file_only(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base = self._mini_checkout(root)
            self._write_stamp(root, base)
            (root / "go" / "kp-recon" / "kp_recon_test.go").write_text(
                "package recon\n", encoding="utf-8"
            )
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "commit", "-q", "-m", "test file"],
                check=True,
            )
            err = io.StringIO()
            with patch.dict(os.environ, {"KP_RUN_NO_OTEL": "1"}), redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(root / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertEqual("", err.getvalue())

    def test_silent_for_docs_only_commit(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base = self._mini_checkout(root)
            self._write_stamp(root, base)
            (root / "README.md").write_text("# doc\n", encoding="utf-8")
            subprocess.run(["git", "-C", str(root), "add", "README.md"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "commit", "-q", "-m", "docs"],
                check=True,
            )
            err = io.StringIO()
            with patch.dict(os.environ, {"KP_RUN_NO_OTEL": "1"}), redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(root / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertEqual("", err.getvalue())

    def test_warns_in_linked_git_worktree(self) -> None:
        import shutil
        import tempfile

        main = Path(tempfile.mkdtemp(prefix="kp-wt-main-"))
        wt = Path(tempfile.mkdtemp(prefix="kp-wt-linked-"))
        try:
            base = self._mini_checkout(main)
            subprocess.run(
                ["git", "-C", str(main), "worktree", "add", "-q", str(wt), "HEAD"],
                check=True,
            )
            self._write_stamp(wt, base)
            (wt / "go" / "kp-recon" / "main.go").write_text(
                "package main\n", encoding="utf-8"
            )
            subprocess.run(["git", "-C", str(wt), "add", "-A"], check=True)
            subprocess.run(
                ["git", "-C", str(wt), "commit", "-q", "-m", "go change"],
                check=True,
            )
            self.assertTrue((wt / ".git").is_file())
            err = io.StringIO()
            with redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(wt / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertIn("kp: aviso:", err.getvalue())
        finally:
            subprocess.run(
                ["git", "-C", str(main), "worktree", "remove", "-f", str(wt)],
                check=False,
            )
            shutil.rmtree(main, ignore_errors=True)
            if wt.exists():
                shutil.rmtree(wt, ignore_errors=True)

    def test_silent_when_stamp_commit_missing_from_repo(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self._mini_checkout(root)
            fake = "cccccccccccccccccccccccccccccccccccccccc"
            self._write_stamp(root, fake)
            (root / "go" / "kp-recon" / "main.go").write_text(
                "package main\n", encoding="utf-8"
            )
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "commit", "-q", "-m", "go change"],
                check=True,
            )
            err = io.StringIO()
            with patch.dict(os.environ, {"KP_RUN_NO_OTEL": "1"}), redirect_stderr(err):
                code = dispatch("kp-recon", [], argv0=str(root / "bin" / "kp-recon"))
            self.assertEqual(3, code)
            self.assertEqual("", err.getvalue())

    def test_kp_no_stale_warn_opt_out(self) -> None:
        import tempfile

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            base = self._mini_checkout(root)
            self._write_stamp(root, base)
            (root / "go" / "kp-recon" / "main.go").write_text(
                "package main\n", encoding="utf-8"
            )
            subprocess.run(["git", "-C", str(root), "add", "-A"], check=True)
            subprocess.run(
                ["git", "-C", str(root), "commit", "-q", "-m", "go change"],
                check=True,
            )
            os.environ["KP_NO_STALE_WARN"] = "1"
            os.environ["KP_RUN_NO_OTEL"] = "1"
            try:
                err = io.StringIO()
                with redirect_stderr(err):
                    code = dispatch(
                        "kp-recon", [], argv0=str(root / "bin" / "kp-recon")
                    )
            finally:
                os.environ.pop("KP_NO_STALE_WARN", None)
                os.environ.pop("KP_RUN_NO_OTEL", None)
            self.assertEqual(3, code)
            self.assertEqual("", err.getvalue())


if __name__ == "__main__":
    unittest.main()
