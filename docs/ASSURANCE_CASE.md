# Security Assurance Case

**Português (Brasil):** [ASSURANCE_CASE.pt_BR.md](ASSURANCE_CASE.pt_BR.md)

This document is the Keen Platypus (KP) security assurance case. It follows the
shape of [alibaba/open-code-review `ASSURANCE_CASE.md`](https://github.com/alibaba/open-code-review/blob/main/ASSURANCE_CASE.md):
system description, trust-boundary diagram, threat → boundary → mitigation,
[Saltzer & Schroeder](https://ieeexplore.ieee.org/document/1451869) mapped to
**this tree**, then OWASP Top 10 / CWE/SANS Top 25 with **Mitigated** or **Not
applicable** and `file:line` evidence.

It is an argument about **first-party wrappers**, not a claim that every
third-party scanner (Nuclei function, nmap, Strix) is memory-safe. Those
binaries stay outside the trust core; KP’s job is to **constrain how they are
invoked**.

## Threat Model

### System Description

KP is a local DevSecOps sidecar that:

1. Runs **native** recon / review / notify tools (Go, FPC, Rust) against a

   **single authorized host** or a local git tree.

1. Dispatches those tools through a **thin Python shim** (`pywrap`) that must

   not contain mission logic ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)).

1. Optionally correlates evidence with a **BYO local or hosted LLM** via the

   operator harness — not a KP-hosted multi-tenant API.

1. May start **opt-in** helpers (Signal REST sidecar, Stage 5 pentest) only

   after explicit confirmation.

### Actors

| Actor                                                   | Trust Level                                                                                                                              |
| -------                                                 | -------------                                                                                                                            |
| Local operator                                          | Trusted — invokes CLI/TUI with full control of config and consent flags                                                                  |
| Git / filesystem tree under review                      | Semi-trusted — diffs and `build.rs` may be adversarial ([#187](https://github.com/FabioLeitao/keen-platypus-share/issues/187))                    |
| Pinned YAML template catalog                            | Semi-trusted until structural validation — treated as **executable input**                                                               |
| Third-party scanner binaries (Nuclei function, nmap, …) | Untrusted code, **constrained argv** + pin                                                                                               |
| Network / scan target                                   | Untrusted — single host only; no CIDR/list                                                                                               |
| LLM provider / harness                                  | Semi-trusted — out of process; KP does not embed API keys in wrappers                                                                    |
| Docker Engine (notify-signal helper)                    | Semi-trusted — image must be digest-pinned and published on loopback only ([#186](https://github.com/FabioLeitao/keen-platypus-share/issues/186)) |

### Trust Boundaries

```
┌─────────────────────────────────────────────────────────────────┐
│  Operator workstation (Trusted Zone)                            │
│                                                                 │
│  ┌──────────┐   ┌────────────┐   ┌───────────────────────────┐  │
│  │ Git/FS   │──▶│ kp-code-   │──▶│ stdout / evidence files   │  │
│  │ (review) │   │ review     │   │ (via kp-redact where used)│  │
│  └──────────┘   └────────────┘   └───────────────────────────┘  │
│        Trust ──▶│◀── Boundary 1                                 │
│                                                                 │
│  ┌──────────┐   ┌────────────┐   ┌──────────┐  ┌─────────────┐  │
│  │ YAML     │──▶│ kp-templat │──▶│ Nuclei   │──▶│ one host   │  │
│  │ catalog  │   │ e-scan     │   │ function │   │ (HTTP/DNS) │  │
│  └──────────┘   └────────────┘   └──────────┘  └─────────────┘  │
│        Trust ──▶│◀── Boundary 2          Trust ──▶│◀── B3       │
│                                                                 │
│  ┌──────────┐   ┌────────────┐                                  │
│  │ pywrap   │──▶│ native bin │  (no mission logic in Python)    │
│  └──────────┘   └────────────┘                                  │
│        Trust ──▶│◀── Boundary 4                                 │
│                                                                 │
│                  ┌────────────┐   ┌──────────────────────────┐  │
│                  │ kp-notify- │──▶│ signal-cli-rest-api      │  │
│                  │ signal     │   │ 127.0.0.1:8080 + digest  │  │
│                  └────────────┘   └──────────────────────────┘  │
│                        Trust ──▶│◀── Boundary 5                 │
└─────────────────────────────────┼───────────────────────────────┘
                     Trust ──────▶│◀────── Boundary 6
                                  │
                        ┌─────────┴──────────┐
                        │ Harness / LLM API  │
                        │ (operator BYO)     │
                        └────────────────────┘
```

1. **Tree → kp-code-review**: the review target may contain hostile Rust

   `build.rs` / proc-macros. Mitigation: **do not compile the target**
   (`fpc/common/kpcodereview.pas:372-382`, issue #187). Semgrep still runs.

1. **YAML catalog → kp-template-scan**: templates are programs. Mitigation:

   structural construct **allowlist** (`go/kp-template-scan/template_format.go:18-48`,
   `scan.go:154-157`) — refuse `code`/`javascript`/`headless`/`exec` rather than
   sandbox them (Hugging Face
   [safetensors vs pickle](https://github.com/huggingface/transformers/blob/main/SECURITY.md)
   principle). Tag allowlist in `argv.go:8-11` is **orthogonal**.

1. **Scanner → network**: `ValidateSingleTarget` (`go/kpscan/target.go:21-40`);

   argv always `-no-interactsh` (`go/kp-template-scan/argv.go`). Live packet
   zero-exfil for template-scan remains an **#183 gap** (stub `tshark` in bats,
   not a field capture). This document **does not close #183**.

1. **Python → native**: `dispatch.run_binary` is `subprocess.run` of a resolved

   binary (`pywrap/src/keen_platypus/dispatch.py:185-188`).

1. **notify-signal → Docker publish**: loopback bind + digest pin

   (`rust/kp-notify-signal/src/lib.rs:14-20`, issue #186).

1. **Harness / LLM**: operator-configured; KP does not ship a public web API.

### Threat Summary

| ID   | Threat                                                           | Boundary           | Mitigation                                                                                                                                      |
| ---- | --------                                                         | ----------         | ------------                                                                                                                                    |
| T1   | RCE via `cargo clippy` compiling a third-party `build.rs`        | 1                  | Skip clippy/build on the review target; Semgrep `p/rust`+`p/secrets` only. First-party crates still get clippy in `scripts/check-all.sh` (#187) |
| T2   | Nuclei YAML `code`/`javascript` engine as pickle-class execution | 2                  | Root-key allowlist + forbidden-key walk; negative tests in `scan_test.go` and `tests/bats/kp_template_scan.bats`                                |
| T3   | Multi-host / CIDR blast radius                                   | 3                  | `ValidateSingleTarget`; empty template dir fails closed (`scan.go:150-152`)                                                                     |
| T4   | Interactsh / OAST exfil via argv or template scalars             | 2–3                | `-no-interactsh` required; `domainHitsExfilNeedle` on argv and YAML scalars; a tshark that dies after start prints `captura NAO ativa`; **empirical** tshark remains #183 |
| T5   | Unsigned / floating scanner binary                               | 2                  | `nuclei.lock.json` sha256 per GOOS/GOARCH (`pin.go:44-64`); skip only under `KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1`, and each skip prints a stderr warning |
| T6   | Signal REST API published on `0.0.0.0:8080` or `:latest` drift   | 5                  | `SIGNAL_CLI_REST_API_PUBLISH` + digest (`lib.rs:14-20`)                                                                                         |
| T7   | Mission logic in the Python layer (language-hop attack surface)  | 4                  | Thin dispatcher only (ADR-0008)                                                                                                                 |
| T8   | Go CGO / libc in release binaries                                | All first-party Go | `CGO_ENABLED=0` in `scripts/cross-compile-kp.sh:31`                                                                                             |

## Secure Design Principles

| Principle                       | How Applied                                                                                                                                                                           |
| -----------                     | -------------                                                                                                                                                                         |
| **Least privilege**             | Single-host scans; Signal sidecar on `127.0.0.1` only; no `cargo` compile of untrusted trees; Go builds with `CGO_ENABLED=0`.                                                         |
| **Fail-safe defaults**          | Intrusive Nuclei tags need **two** flags; empty YAML catalog refuses download; missing lock hash refuses scan; clippy-on-target is off.                                               |
| **Complete mediation**          | Every template file is parsed before Nuclei starts (`validateTemplateDir`). Every scan target goes through `ValidateSingleTarget`.                                                    |
| **Economy of mechanism**        | pywrap does not reimplement scanners. Template policy is “allow listed constructs”, not a YAML sandbox.                                                                               |
| **Open design**                 | This case, ADRs, and wrapper sources are in the public repo. Pins and allowlists are reviewable, not secret.                                                                          |
| **Separation of privilege**     | Binary pin (`nuclei.lock.json`) ≠ YAML allowlist (`template_format.go`) ≠ tag allowlist (`argv.go`) ≠ optional tshark wrap.                                                           |
| **Least common mechanism**      | Each wrapper is a separate native binary; Python only locates and execs it.                                                                                                           |
| **Psychological acceptability** | Defaults (no clippy-on-target, loopback Signal, no Interactsh) require no extra flags. Dangerous modes are **named** opt-in (`--allow-intrusive-tags`, `--confirmo-tags-intrusivas`). |

## Countermeasures Against Common Weaknesses

| Weakness                                       | Applicability                                                                                                                                                                                                                                                            | Status                                                                      |
| ----------                                     | ---------------                                                                                                                                                                                                                                                          | --------                                                                    |
| **A03:2021 Injection** (CWE-78)                | Nuclei is exec’d with an explicit argv list (`buildNucleiArgv`); pywrap uses `subprocess.run([binary, *args])` (`dispatch.py:188`). Review wrappers do not `sh -c` the target path. Hostile **compile** of review targets is refused (`kpcodereview.pas:372-382`, #187). | Mitigated (wrappers). Third-party scanner internals are out of scope.       |
| **A03:2021 Injection** (CWE-94 / template RCE) | YAML `code`/`javascript`/`headless`/`exec` keys rejected (`template_format.go:29-48`, `forbiddenTemplateKey`). Custom `!!python` / `!!binary` tags rejected (`forbiddenYAMLTag`, `template_format.go:50-63`).                                                            | Mitigated for pinned catalog + `--templates`.                               |
| **A01:2021 Broken Access Control** (CWE-22)    | KP does not implement OCR-style `WithinBase` file writes from LLM paths. Template I/O is `os.CreateTemp` / local catalog walk — no symlink jail claimed. Scan target is a hostname/IP, not a file write API.                                                             | Not applicable (no LLM-directed filesystem writer in these wrappers)        |
| **A02:2021 Cryptographic Failures**            | Digest pin for Signal image (`lib.rs:14-17`); sha256 pin for Nuclei (`pin.go:31-41`). TLS for NVD lookup is Go `net/http` defaults in `kp-cve-lookup`.                                                                                                                   | Mitigated where KP originates TLS/pins                                      |
| **A07:2021 Auth Failures** (CWE-798)           | No hardcoded PATs in wrappers; Signal image reference is a public digest, not a credential.                                                                                                                                                                              | Mitigated                                                                   |
| **A05:2021 Security Misconfiguration**         | Default tags exclude `intrusive`/`dos` (`argv.go:8-11`). Docker publish is loopback (`lib.rs:20`).                                                                                                                                                                       | Mitigated                                                                   |
| **A06:2021 Vulnerable Components**             | `scripts/check-all.sh` / `.github/workflows/security.yml` (gitleaks, osv-scanner, semgrep, zizmor). Dependabot on the repo.                                                                                                                                              | Mitigated (process)                                                         |
| **A08:2021 Software Integrity**                | Nuclei binary pin; Signal digest; Go `CGO_ENABLED=0` cross-compile.                                                                                                                                                                                                      | Mitigated                                                                   |
| **A09:2021 Logging Failures**                  | Scan stdout piped through `kp-redact` on the template-scan path (`scan.go` redact bin).                                                                                                                                                                                  | Mitigated (redact pipeline)                                                 |
| **A10:2021 SSRF**                              | Outbound HTTP from template-scan is the **operator-chosen single target** after port confirm (`kpscan/http.go:37`). No URL from YAML `interactsh` keys.                                                                                                                  | Mitigated (constrained target). Residual: Nuclei still speaks to that host. |
| **CWE-416 / CWE-787**                          | First-party Go with `CGO_ENABLED=0`. FPC/Rust wrappers are memory-managed in their languages; not claimed equivalent to Go’s GC.                                                                                                                                         | Not applicable to third-party Nuclei; Mitigated for first-party Go          |

## Pickle vs safetensors (templates)

Hugging Face documents why **safetensors** beats “pickle in a sandbox”: the
execution surface is removed. KP applies the same idea to Nuclei YAML:

- **Do not** treat `code:` / `javascript:` engines as acceptable if we

  “trust the operator catalog.”

- **Do** parse and **refuse** those constructs in `validateTemplateFile`

  before any scanner process starts.

- Tag allowlists (`technology,ssl,dns,…`) do **not** replace this check: a

  template can carry `code:` under an innocent tag.

## What this case does not claim

- **Issue #183** empirical live `tshark` zero-exfil on template-scan — still

  open. Bats use stubs. Do not close #183 from this document or the YAML
  allowlist PR.

- **Issue #184** Saltzer mapping in other docs may remain partial; this file

  is the dedicated case for the current tree including #186 and #187.

- OCR viewer DNS-rebinding controls — KP has **no** local HTTP review viewer.

## Automated Verification

| Check                    | Tool                                                              | When                      |
| -------                  | ------                                                            | ------                    |
| YAML construct allowlist | `go test` in `go/kp-template-scan` + bats `kp_template_scan.bats` | `./scripts/check-all.sh`  |
| Nuclei argv / pin        | same package tests                                                | local + CI `security.yml` |
| Clippy-not-on-target     | `tests/bats/kp_code_review_rust.bats`                             | check-all                 |
| Signal bind + digest     | `rust/kp-notify-signal` unit tests (`lib.rs:145-148`)             | check-all                 |
| Secrets / deps           | gitleaks, osv-scanner, semgrep                                    | CI + check-all            |
