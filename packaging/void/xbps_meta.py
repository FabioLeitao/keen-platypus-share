"""Print what xbps-create needs: line 1 is the version, line 2 the dependency list.

Usage: xbps_meta.py PYPROJECT STAGE_TREE
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

GLIBC_FLOOR = (2, 34)
# xbps orders alpha, beta and rc before the release, but a bare "b1" after it.
_PRE = {"a": "alpha", "b": "beta", "rc": "rc"}


def xbps_version(pep440: str) -> str:
    match = re.fullmatch(r"(\d+(?:\.\d+)*)(?:(a|b|rc)(\d+)|(\.post\d+))?", pep440)
    if not match:
        raise ValueError(f"versão sem equivalente em xbps: {pep440!r}")
    base, pre, serial, post = match.groups()
    return base + (f"{_PRE[pre]}{serial}" if pre else post or "")


def depends(tree: Path) -> str:
    """Dependencies of the tree. glibc follows the newest symbol version the ELF files name."""
    glibc = GLIBC_FLOOR
    libgcc = False
    found = False
    for path in tree.rglob("*"):
        if path.is_symlink() or not path.is_file():
            continue
        data = path.read_bytes()
        if not data.startswith(b"\x7fELF"):
            continue
        found = True
        libgcc = libgcc or b"libgcc_s.so.1" in data
        for major, minor in re.findall(rb"GLIBC_(\d+)\.(\d+)", data):
            glibc = max(glibc, (int(major), int(minor)))
    if not found:
        raise ValueError(f"nenhum binário ELF em {tree}")
    deps = ["python3>=3.9_1", f"glibc>={glibc[0]}.{glibc[1]}_1"]
    if libgcc:
        deps.append("libgcc>=0")
    return " ".join(deps)


def main(argv: list[str]) -> int:
    import tomllib  # build host only; the installed package never runs this file

    pyproject, tree = map(Path, argv)
    version = tomllib.loads(pyproject.read_text(encoding="utf-8"))["project"]["version"]
    print(xbps_version(version))
    print(depends(tree))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main(sys.argv[1:]))
    except (OSError, ValueError) as exc:
        sys.exit(f"xbps_meta: {exc}")
