# Changelog

**Português (Brasil):** [CHANGELOG.pt_BR.md](CHANGELOG.pt_BR.md)

Versions follow [Semantic Versioning](https://semver.org/). Before 1.0.0, a minor version may
change commands or output formats.

## [0.10.1] - 2026-12-31

The release right after 0.1.0. No version was published between the two.

- `kp-tui` refuses an unknown argument with exit status 2 instead of opening the interface.

## [0.1.0] - 2026-12-31

First cut. **DevSecOps sidecar, BYO-LLM / harness-agnostic.** The mission is narrow: recon and code
review. Deep-test is opt-in.

### What it does

- **Recon of one authorized target.** `kp-recon` runs RDAP and `nmap`. `kp-vuln-scan` runs `curl`,
  `whatweb`, `nikto` and `openssl` checks, with `tshark` as an opt-in. Ranges, lists and wildcards are
  refused.
- **CVE lookup.** `kp-cve-lookup` queries the NVD. `kp-stage4` joins the CVE ids already present in
  the evidence and does not judge exploitability.
- **Code review.** `kp-code-review` runs deterministic checks. `kp-review-phased` reviews a PR or a
  diff in phases through the configured harness, and external model tiers need explicit consent
  (`--allow-external-tier`).
- **Code and supply-chain scan.** `kp-code-security` drives scanners you install (gitleaks, semgrep,
  osv-scanner, grype, bandit, shellcheck, zizmor, ruff and others) and records which ones ran.
- **Your model, your harness.** Model calls go through the command in `KP_HARNESS_CMD` (default
  `zero`). KP ships no model and no API key.
- **Evidence out.** `kp-redact` masks sensitive values, `kp-receipt-validate` checks receipts, and
  `kp-publish` writes reports for dev, PMO and CISO readers (PDF and DOCX need `pandoc`).
- **Deep-test, opt-in.** `kp-deep-test` wraps a Strix installation you provide. It never starts by
  itself, and it requires a target, a scope, a budget and a turn limit.

### Packaging

- Linux x86_64 with glibc 2.34 or newer and Python 3.9 or newer.
- Channels: PyPI (wheel with the compiled binaries, no sdist), deb, rpm, Arch and Void glibc (xbps).
- FreeBSD 15 amd64: a native `.pkg`, tested in a VM. `kp-template-scan` refuses to scan there, because no
  nuclei hash is pinned for FreeBSD. FreeBSD 14 is not covered.
- Windows only through WSL2, with the deb or the rpm.
- External scanners, the harness and the models are not bundled. See [SETUP.md](SETUP.md).

### License

- The [LICENSE](LICENSE) is now the public proprietary text: evaluation use only, all rights reserved.

### Roadmap, not in 0.1.0

- Alpine and Void musl packages.
- macOS (Homebrew) is under study, with no date.
- `kp-striker`, the native deep-test engine, has phase 1 in the source tree. It is not one of the
  installed commands, and live attack confirmation is not built.
- The red-to-blue loop and the SARIF-to-GRC report.
- PR comments on GitLab and Bitbucket. Today only GitHub is covered.

### What it is not

- Not a multi-tenant scanner, a web service or a dashboard.
- Not a replacement for a human pentest or a human reviewer. Output is evidence, not a legal or
  compliance conclusion.
- Not permission to scan. You need authorization for every target.
- Not an autonomous attacker and not an implicit merge gate.
- Not open source.
