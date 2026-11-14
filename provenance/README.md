# Provenance directory

Tracked: this README only.

Generated on the release job (gitignored):

- `local-provenance.json` — unsigned local evidence (`keen-platypus.local-provenance.v1`). **Not SLSA.**
- `kp.intoto.jsonl` — Sigstore DSSE bundle from `actions/attest-build-provenance` (OIDC).
- `release-subjects.json` — SHA-256 map of attested files (also not a signature).
- `attest-subject-paths.txt` — relative paths fed to `attest-build-provenance`.

Local development: `scripts/emit-provenance.sh` writes `scripts/.cache/provenance.json`.
Do not rename that file to imply a signed SLSA level.

Independent check after a GitHub Release exists (same subject bytes on disk, including
natives if using `--require-binaries`):

```bash
gh attestation verify sbom/sbom-application.cdx.json --repo DataBoar/keen-platypus
./scripts/verify-slsa.sh --require --require-signature --require-binaries
```
