# ADR 0010 — Dual CycloneDX SBOM and local provenance (no GHAS expansion)

- **Status:** Accepted
- **Date (UTC):** 2026-09-20
- **Authors:** Fabio Leitao (Cursor, keen-platypus)
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-20:** Proposed — issue #196; Data Boar dual-SBOM class (data-boar ADR-0003 /
  data-boar#1950). Operator ratification required; do not self-accept.
- **2026-09-20:** Amendment (Proposed) — GitHub OIDC build provenance for release
  subjects (`actions/attest-build-provenance`); local JSON remains unsigned. SPDX
  export is out of scope.
- **2026-09-20:** Amendment (Proposed) — release job also attests native GO/Rust/FPC
  binaries from the SBOM inventory (`verify-slsa.sh --require-binaries`). Still no
  numbered SLSA Build level.
- **2026-09-20:** Amendment (Proposed) — SPDX JSON export **deferred** (issue #197).
  CycloneDX remains the only committed SBOM class. GitHub dependency-graph SPDX is a
  different inventory and is not adopted as product truth. Do not self-accept.
- **2026-09-20:** Amendment (Proposed) — local provenance records GitHub workflow
  inputs (`GITHUB_EVENT_NAME` / `REF` / `SHA` / `RUN_ID` / `WORKFLOW` / `JOB` when set).
  `GITHUB_SHA` must match `git HEAD` or emit fails. CI uploads dual SBOM + that JSON as
  a workflow artifact (not GHAS, not a Release).
- **2026-09-26:** Accepted — explicit operator ratification (chat, 2026-09-26).

## Context

Keen Platypus ships polyglot native binaries (Go, Rust, FPC) plus a thin Python/pipx
dispatcher (`pywrap/`). Issue #11 established scanner CI. It did not define which SBOM
**class** is required, how runtime artifacts bind to a commit, or how operators fail closed
when evidence is missing.

Sibling products (data-boar, sweeping-squirrel) treat **two** CycloneDX documents as the
contract: (1) resolved dependencies / application graph, (2) the actual distributable or
runtime surface. SPDX-only or Syft-as-source-of-truth is not the house rule.

This repository has **no** container image. GHAS/CodeQL expansion is out of scope unless the
operator explicitly approves it.

## Relationship to Data Boar ADR-0003 (read 2026-09-26)

Data Boar [ADR-0003](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0003-sbom-roadmap-cyclonedx-then-syft.md)
(as amended by [data-boar#1950](https://github.com/DataBoar/data-boar/issues/1950)) defines the
**house class**: exactly **two** CycloneDX JSON inventories committed under `sbom/` — (1)
**application** resolved dependency graph, (2) **runtime / packaged surface** — with wrapper
scripts as the only generators and `check-sbom` fail-closed invariants. Keen Platypus **mirrors
that class** using the same canonical filenames (`sbom/sbom-application.cdx.json`,
`sbom/sbom-runtime.cdx.json`) [V].

**Deliberate differences** (not a second SBOM format):

| Topic | Data Boar (ADR-0003 / #1950) | Keen Platypus (this ADR) |
| ----- | ---------------------------- | ------------------------ |
| Runtime surface | Syft on a **built Docker image** (`sbom-docker-image.cdx.json` → runtime) | Native Go/Rust/FPC binaries + pipx shim in `sbom-runtime.cdx.json`; **no** official container image [V] |
| Application graph | `uv export` + `cyclonedx-py` + merged Rust lockfile | `go list` / `Cargo.lock` / Python build requires; FPC **`kp:fpc-crates=not-applicable`** (no crate graph) [V] |
| SPDX export | Not the focus of ADR-0003 | **Deferred** — issue [#197](https://github.com/FabioLeitao/keen-platypus-share/issues/197); CycloneDX remains the only committed SBOM class |
| Signed provenance | Local JSON `signed_slsa: false`; OIDC bundle `data-boar.intoto.jsonl` on tag/release [S] | Local JSON `signed_slsa: false` (`scripts/lib/kp_provenance.py`); OIDC bundle `provenance/kp.intoto.jsonl` via `.github/workflows/release-slsa.yml` [V] |

Flagship Phase B (Syft on Docker) is **not** copied here because KP does not ship that artifact;
the **two-document contract** is what is mirrored, not the Syft-on-image mechanism.

## Decision

1. **Application CycloneDX 1.5** (`sbom/sbom-application.cdx.json`) enumerates third-party
   Go modules from `go list` (resolved graph, including transitives), Rust packages from
   each `Cargo.lock`, and Python **build-system** requires. FPC has **no crate graph** —
   record `kp:fpc-crates=not-applicable`. Inherited `GOFLAGS=-mod=vendor` is cleared in the
   `go list` subprocess. Modules with a `vendor/` directory use `go list -mod=vendor -m`
   (not `-m all`, which Go cannot compute from vendor). Direct `go.mod` requires must
   appear in that list or generation fails closed. There is **no** go.mod-only fallback.
2. **Runtime CycloneDX 1.5** (`sbom/sbom-runtime.cdx.json`) describes the packaged executable
   set (native binaries + pipx shim). Container/image SBOM is **not applicable** until a
   Dockerfile/image is an official artifact. Per-build SHA-256 hashes are **not** committed
   (volatile); `check-sbom` verifies hashes live when binaries exist.
3. **Local provenance** (`scripts/emit-provenance.sh` → gitignored JSON) binds HEAD, product
   version, toolchain strings, SBOM file digests, optional binary digests, and GitHub
   workflow inputs when `GITHUB_*` is set. `GITHUB_SHA` must equal `git rev-parse HEAD`.
   It is **not** a Sigstore/SLSA attestation. The document MUST set `signed_slsa: false`.
   A separate GitHub Actions job (`.github/workflows/release-slsa.yml`) issues an in-toto DSSE bundle
   via OIDC (`actions/attest-build-provenance`, SHA-pinned). `verify-slsa.sh --require`
   binds subject SHA-256 values to the dual SBOM files, `provenance/local-provenance.json`,
   and any native binaries present. `--require-binaries` requires the full SBOM native
   inventory on disk and in the bundle (release job). `--require-signature` requires a
   non-empty DSSE `signatures` array; it does **not** replace `gh attestation verify`.
   Inventing a signed bundle in git is forbidden.
4. **Wrappers are the source of truth:** `generate-sbom.sh`, `check-sbom.sh`,
   `emit-provenance.sh`, `verify-provenance.sh`, `verify-slsa.sh`. `scripts/check-all.sh`
   and CI invoke those scripts. YAML must not regenerate CycloneDX by a second method.
5. **Fail closed:** missing dual SBOM files, stale committed JSON vs regenerate, provenance
   digest mismatch, `GITHUB_SHA` ≠ git HEAD when that env is set, SLSA subject digest mismatch when a bundle is required, missing native
   inventory when `--require-binaries` is set, or forbidden substrings (home paths, PEM
   private-key headers, sample secret markers) exit non-zero.
6. **No CodeQL/GHAS product expansion** in this ADR. Third-party Actions stay SHA-pinned
   (existing `security.yml` contract).

## Consequences

- Operators regenerate SBOMs after dependency changes (`scripts/generate-sbom.sh`).
- Signed release attestation is minted only on GitHub (OIDC), not by this laptop gate.

## References

- [keen-platypus#196](https://github.com/FabioLeitao/keen-platypus-share/issues/196)
- [keen-platypus#197](https://github.com/FabioLeitao/keen-platypus-share/issues/197) — SPDX evaluation (deferred)
- [keen-platypus#198](https://github.com/FabioLeitao/keen-platypus-share/issues/198) — SLSA OIDC
- [PLAN_KP_DUAL_SBOM_PROVENANCE.md](../plans/PLAN_KP_DUAL_SBOM_PROVENANCE.md)
- [PLAN_KP_SPDX_EVALUATION.md](../plans/PLAN_KP_SPDX_EVALUATION.md)
- [RELEASE_PROVENANCE.md](../RELEASE_PROVENANCE.md)
- Data Boar [ADR-0003](https://github.com/DataBoar/data-boar/blob/main/docs/adr/ADR-0003-sbom-roadmap-cyclonedx-then-syft.md) (SBOM class); [data-boar#1950](https://github.com/DataBoar/data-boar/issues/1950); data-boar `.github/workflows/sbom.yml` attest pin [S]
