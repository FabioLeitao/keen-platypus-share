# Void Linux package (xbps, glibc x86_64)

`nfpm` does not write `.xbps`, so Void has its own two scripts (#369).

```bash
scripts/release/stage-tree.sh    # the install tree every channel ships
scripts/release/build-void.sh    # dist/void/keen-platypus-<version>_1.x86_64.xbps + x86_64-repodata
scripts/release/smoke-void.sh    # installs it in a clean Void container, runs it, removes it
```

Install on a Void machine from the directory that holds both files:

```bash
sudo xbps-install -S -R /path/to/dist/void keen-platypus
sudo xbps-remove -R keen-platypus
```

## Why `xbps-create` and not `xbps-src`

The staged tree already has the finished binaries. `xbps-src` would clone `void-packages` and
bootstrap a build root only to copy them. `xbps-create` is in the official Void image, needs no
network and writes the same package format. The cost: `xbps-src` finds library dependencies by
itself, so `xbps_meta.py` reads the glibc floor and `libgcc` from the binaries instead.

## Limits

- Proprietary licence: a local file or our own repository, never the official Void repository.
- The package is not signed. xbps accepts that for a local directory. A repository served over HTTP
  must be signed with the owner's key (`xbps-rindex --sign` and `--sign-pkg`).
- This package is glibc only: its Pascal binaries need the glibc loader. A musl package is possible
  later. On 2026-12-31 all 19 Pascal programs compiled inside Void musl with its own `fpc` 3.2.0 and
  answered `--version`. Nothing beyond `--version` was tested there.

`KP_CONTAINER_CMD` (default `podman`), `KP_VOID_IMAGE` and `KP_VOID_REVISION` override the defaults.
