# Release provenance (Keen Platypus)

**Português (Brasil):** [RELEASE_PROVENANCE.pt_BR.md](RELEASE_PROVENANCE.pt_BR.md)

## Two documents (do not conflate)

| Artifact                                                               | What it is                                                                                                    | What it is not                                               |
| --------                                                               | ----------                                                                                                    | --------------                                               |
| `scripts/.cache/provenance.json` or `provenance/local-provenance.json` | Local JSON: commit, version, SBOM digests, optional binary hashes, optional `workflow_inputs` from `GITHUB_*` | Not SLSA, not Sigstore, not a signing key                    |
| `provenance/kp.intoto.jsonl`                                           | in-toto DSSE from GitHub OIDC (`actions/attest-build-provenance`)                                             | Not produced on a laptop; no Cosign private key in this repo |

This workflow does **not** claim a numbered SLSA Build level beyond “GitHub-issued build provenance attestation for the listed subjects.” Cryptographic verification of the GitHub bundle is `gh attestation verify`. `scripts/verify-slsa.sh --require-signature` only checks that a DSSE `signatures` array is **present** and that **subject SHA-256 values match files on disk**.

## Subjects bound

Always:

- `sbom/sbom-application.cdx.json`
- `sbom/sbom-runtime.cdx.json`
- `provenance/local-provenance.json` (emitted in CI with `KP_PROVENANCE_OUT`)

On the release job (`--require-binaries`): every native path in the SBOM inventory
(`GO_BINS`, Rust crates from `build-native-bins.sh`, `FPC_BINS`), including
`go/kp-license-check/kp-license-check`. Those binaries are the **linux/amd64 outputs of
that job**, not Windows/macOS cross builds. When a GitHub Release already exists for the
tag, `release-upload-paths` attaches **the same attested files** plus the DSSE bundle
sidecars (`kp.intoto.jsonl`, `release-subjects.json`, `attest-subject-paths.txt`). Local
`check-all` still runs `verify-slsa.sh` **without** `--require` / `--require-binaries`.

## When it runs

`.github/workflows/release-slsa.yml` on `v*` tags, published GitHub Releases, and `workflow_dispatch`.

## Operator review (issue #196)

`security.yml` job `supply-chain` uploads `kp-dual-sbom-local-provenance` (dual CycloneDX +
`provenance/local-provenance.json`) via SHA-pinned `actions/upload-artifact`. That is
**workflow evidence**, not a GitHub Release and not GHAS. Release attachment remains
`release-slsa.yml` when a Release exists.

`GITHUB_SHA` in local provenance must match `git rev-parse HEAD` or `emit-provenance` fails.

## Local gate

`./scripts/check-all.sh` runs `verify-slsa.sh` **without** `--require` so a clone without a bundle stays fail-closed on SBOM/local provenance and does not pretend to have Sigstore. Unittests cover missing, digest mismatch, unsigned DSSE, matching JSON subjects, missing natives, and native digest mismatch.

## Offline install verification (`kp-release-verify`, #245 / #223 scope a)

For air-gapped or offline installs, copy the **release tree** (binaries, both SBOMs, and
`provenance/local-provenance.json` from the GitHub Release or internal mirror) into an install
directory. Then run (no network):

```bash
kp-release-verify --install-dir /path/to/install --provenance /path/to/install/provenance/local-provenance.json
```

The command recomputes SHA-256 for every artifact listed in the provenance JSON and for both SBOM
files; it exits non-zero on any missing path, digest mismatch, or invalid provenance. It does
**not** call `gh attestation verify` or download trust material — attestation verification needs a
one-time online step or a pre-staged Sigstore/GitHub trust bundle (see `verify-slsa.sh` / release
docs). After a successful verify, point `KP_BIN` (or your layout) at the unpacked natives.

`kp-install` and harness setup assume network; air-gapped sites stage releases manually.

### Open questions (packaging — not in this PR)

- Whether to ship deb/rpm/Homebrew/container images with embedded `kp-release-verify` hooks
- Default install root vs pipx-only layout on offline hosts
- Whether post-install systemd units should invoke verify automatically

SPDX JSON export is **issue #197** (`PLAN_KP_SPDX_EVALUATION.md`): deferred; not generated
here. SLSA/OIDC is **issue #198**.
