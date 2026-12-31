"""Wheel build hook (#369): embed the release install tree and tag the wheel for its platform.

Without KP_STAGE_TREE this is the plain dispatcher wheel, which only works next to a checkout.
scripts/release/build-wheel.sh sets it to the output of scripts/release/stage-tree.sh.
"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any

from hatchling.builders.hooks.plugin.interface import BuildHookInterface

PLATFORM = "linux-amd64"
# stage-tree.sh refuses any binary that needs a newer glibc than this tag promises.
WHEEL_TAG = "py3-none-manylinux_2_34_x86_64"


class CustomBuildHook(BuildHookInterface):
    def initialize(self, version: str, build_data: dict[str, Any]) -> None:
        stage = os.environ.get("KP_STAGE_TREE", "").strip()
        if not stage or version == "editable":
            return
        tree = Path(stage)
        if (
            not tree.is_absolute()
            or not (tree / "go" / "kp-recon" / "kp-recon").is_file()
        ):
            raise ValueError(f"KP_STAGE_TREE is not a release install tree: {stage!r}")
        build_data["force_include"][str(tree)] = f"keen_platypus/payloads/{PLATFORM}"
        build_data["pure_python"] = False
        build_data["tag"] = WHEEL_TAG
