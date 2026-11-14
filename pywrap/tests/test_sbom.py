from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]


class DualSbomTests(unittest.TestCase):
    def test_committed_pair_matches_generate_and_has_no_home_paths(self) -> None:
        env = os.environ.copy()
        env["KP_ROOT"] = str(REPO)
        subprocess.run(
            ["python3", str(REPO / "scripts/lib/kp_sbom_cdx.py"), "--check"],
            cwd=REPO,
            check=True,
            env=env,
        )
        app = (REPO / "sbom/sbom-application.cdx.json").read_text(encoding="utf-8")
        rt = (REPO / "sbom/sbom-runtime.cdx.json").read_text(encoding="utf-8")
        for blob in (app, rt):
            self.assertNotIn("/home/", blob)
            self.assertNotIn("BEGIN PRIVATE", blob)
            self.assertIn('"bomFormat": "CycloneDX"', blob)
        app_obj = json.loads(app)
        props = {p["name"]: p["value"] for p in app_obj["metadata"]["properties"]}
        self.assertEqual(props["kp:fpc-crates"], "not-applicable")
        self.assertEqual(props["kp:image"], "none")
        self.assertEqual(props["kp:python-runtime-deps"], "none")
        rt_obj = json.loads(rt)
        rt_props = {p["name"]: p["value"] for p in rt_obj["metadata"]["properties"]}
        self.assertEqual(rt_props["kp:image"], "none")
        names = {c.get("name") for c in app_obj.get("components", [])}
        self.assertIn("gopkg.in/yaml.v3", names)
        self.assertIn("github.com/DataBoar/license-studio", names)
        # Transitive of yaml.v3 from `go list -m all` — fails if the generator
        # is weakened to go.mod direct requires only.
        self.assertIn("gopkg.in/check.v1", names)

    def test_go_list_third_party_is_subset_of_application_bom(self) -> None:
        """Independent `go list` (GOFLAGS cleared) vs committed application SBOM."""
        sys.path.insert(0, str(REPO / "scripts" / "lib"))
        from kp_sbom_cdx import GO_FIRST_PARTY_PREFIX, go_modules_for_dir  # noqa: E402

        app = json.loads(
            (REPO / "sbom/sbom-application.cdx.json").read_text(encoding="utf-8")
        )
        names = {c.get("name") for c in app.get("components", [])}
        for gomod in sorted((REPO / "go").glob("*/go.mod")):
            for m in go_modules_for_dir(gomod.parent):
                path = m.get("Path") or ""
                if not path or path.startswith(GO_FIRST_PARTY_PREFIX):
                    continue
                self.assertIn(
                    path,
                    names,
                    msg=f"{path} from go list in {gomod.parent.name} missing from application SBOM",
                )

    def test_provenance_verify_roundtrip_without_inventing_attestation(self) -> None:
        env = os.environ.copy()
        env["KP_ROOT"] = str(REPO)
        for key in list(env):
            if key.startswith("GITHUB_"):
                env.pop(key, None)
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "provenance.json"
            env["KP_PROVENANCE_OUT"] = str(out)
            subprocess.run(
                ["python3", str(REPO / "scripts/lib/kp_provenance.py"), "emit"],
                cwd=REPO,
                check=True,
                env=env,
            )
            subprocess.run(
                ["python3", str(REPO / "scripts/lib/kp_provenance.py"), "verify"],
                cwd=REPO,
                check=True,
                env=env,
            )
            doc = json.loads(out.read_text(encoding="utf-8"))
            self.assertEqual(doc["schema"], "keen-platypus.local-provenance.v1")
            self.assertEqual(doc["attestation"]["status"], "missing")
            self.assertIs(doc["signed_slsa"], False)
            self.assertFalse(doc["workflow_inputs"]["recorded"])
            self.assertEqual(doc["workflow_inputs"]["github"], {})
            self.assertNotIn("/home/", json.dumps(doc))

    def test_provenance_records_matching_github_workflow_inputs(self) -> None:
        env = os.environ.copy()
        env["KP_ROOT"] = str(REPO)
        for key in list(env):
            if key.startswith("GITHUB_"):
                env.pop(key, None)
        head = subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=REPO, text=True
        ).strip()
        env["GITHUB_SHA"] = head
        env["GITHUB_REF"] = "refs/heads/security/196-dual-sbom-provenance"
        env["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        env["GITHUB_WORKFLOW"] = "Dual SBOM + provenance"
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "provenance.json"
            env["KP_PROVENANCE_OUT"] = str(out)
            subprocess.run(
                ["python3", str(REPO / "scripts/lib/kp_provenance.py"), "emit"],
                cwd=REPO,
                check=True,
                env=env,
            )
            subprocess.run(
                ["python3", str(REPO / "scripts/lib/kp_provenance.py"), "verify"],
                cwd=REPO,
                check=True,
                env=env,
            )
            doc = json.loads(out.read_text(encoding="utf-8"))
            self.assertTrue(doc["workflow_inputs"]["recorded"])
            self.assertEqual(doc["workflow_inputs"]["github"]["GITHUB_SHA"], head)
            self.assertEqual(
                doc["workflow_inputs"]["github"]["GITHUB_REF"], env["GITHUB_REF"]
            )

    def test_provenance_fails_closed_on_github_sha_mismatch(self) -> None:
        env = os.environ.copy()
        env["KP_ROOT"] = str(REPO)
        for key in list(env):
            if key.startswith("GITHUB_"):
                env.pop(key, None)
        env["GITHUB_SHA"] = "0" * 40
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "provenance.json"
            env["KP_PROVENANCE_OUT"] = str(out)
            proc = subprocess.run(
                ["python3", str(REPO / "scripts/lib/kp_provenance.py"), "emit"],
                cwd=REPO,
                env=env,
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("GITHUB_SHA does not match", proc.stderr)

    def test_release_verify_install_shared_fixture(self) -> None:
        fixture = REPO / "testdata/release-verify/minimal"
        prov = fixture / "provenance/local-provenance.json"
        bin_path = REPO / "go/kp-release-verify/kp-release-verify"
        if not bin_path.is_file():
            subprocess.run(
                ["go", "build", "-o", str(bin_path), "."],
                cwd=REPO / "go/kp-release-verify",
                check=True,
            )
        subprocess.run(
            [
                str(bin_path),
                "--install-dir",
                str(fixture),
                "--provenance",
                str(prov),
            ],
            cwd=REPO,
            check=True,
        )

    def test_sbom_dir_has_no_spdx_sidecar_inventory(self) -> None:
        sys.path.insert(0, str(REPO / "scripts" / "lib"))
        from kp_sbom_cdx import reject_spdx_sidecars, spdx_sidecar_paths  # noqa: E402

        self.assertEqual(spdx_sidecar_paths(REPO), [])
        reject_spdx_sidecars(REPO)

    def test_spdx_sidecar_fails_closed(self) -> None:
        sys.path.insert(0, str(REPO / "scripts" / "lib"))
        from kp_sbom_cdx import reject_spdx_sidecars  # noqa: E402

        with tempfile.TemporaryDirectory() as raw:
            tmp = Path(raw)
            sbom = tmp / "sbom"
            sbom.mkdir()
            (sbom / "sbom-application.spdx.json").write_text("{}\n", encoding="utf-8")
            with self.assertRaises(SystemExit) as ctx:
                reject_spdx_sidecars(tmp)
            self.assertIn("SPDX sidecar", str(ctx.exception))
