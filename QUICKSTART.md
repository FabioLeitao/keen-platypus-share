# QUICKSTART — one full mission, from gate to report

**Português (Brasil):** [QUICKSTART.pt_BR.md](QUICKSTART.pt_BR.md)

Human copy-paste path against **one authorized lab target** (replace `127.0.0.1` with yours —
same single-target validation as the wrappers). End-to-end exercised on **2026-09-10** (gate →
recon → vuln-scan → CVE → envelope → nine published artifacts). Per-tool detail:
`SETUP.md` (§5 verification, §6 Signal, §7 webhook, §8 OTel, §9 health, §10 publish). Agent (LLM)
path: `skills/security-recon/SKILL.md`.

## Choose a path

One line per color. The full table is the [README](README.md). The red gate exists only on `kp-stage4 --confirm-escalate`. Direct `kp-striker` has no gate.

| Color | First command | Authorization |
| --- | --- | --- |
| blue (recon + vuln scan) | `kp-health --target 127.0.0.1 --port 443 --https` | lab target; the sections below continue this path |
| blue (code & supply chain) | `kp-code-security run --root . --out /tmp/kp-cs-out` | none beyond the repo you point at |
| orange (code review) | `kp-code-review <path>` | none |
| red (pentest) | `kp-stage4 --cve FILE --evidence PATH --confirm-escalate --target 127.0.0.1` | this is the gated path; it starts `kp-striker` only after `--confirm-escalate` |
| white (governance & GRC) | `kp-receipt-validate <receipt.json>` | none; SARIF → GRC via scribe-panda is planned |
| purple (red ↔ blue) | `kp-stage4 --cve FILE --evidence PATH --confirm-escalate --target 127.0.0.1` | same gate as red; red → blue not built ([keen-platypus#423](https://github.com/FabioLeitao/keen-platypus-share/issues/423)) |

Direct `kp-striker` attacks the target you give it, with no gate; use it only on a target you are authorized to test. The budget is `--max-turns`.

## 0. Pre-scan gate (recommended)

```bash
kp-health --target 127.0.0.1 --port 443 --https
```

Exit 0 = target answers, proceed. Non-zero = stop; do not burn nmap/nikto time on a dead host.
(`kp-health` alone checks **your machine**, not the scan target.)

## 1. Recon — port/service inventory

```bash
kp-recon 127.0.0.1 | tee recon.txt
```

`nmap -sV --open` under its own timeout (default 60s; a full localhost scan may need more:
`KP_RECON_NMAP_TIMEOUT=280 kp-recon ...`). In the real run: 15 open ports
(22/OpenSSH 9.6p1, 80/nginx 1.31.4, …). A timeout is **not** a wrapper failure — `runNmap`
prints a timeout line and `kp-recon` still exits 0 (`go/kp-recon/nmap.go`).

## 2. Vuln-scan — web fingerprint + misconfigs

```bash
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt | tee vuln.txt
```

whatweb + `curl -I` + nikto on stage-1 ports (or pipe:
`kp-recon <target> | kp-vuln-scan <target>` with no file). Timeouts:
`KP_VULN_SCAN_{WHATWEB,CURL,NIKTO}_TIMEOUT` (defaults 20/8/120s per `go/kp-vuln-scan/vuln.go`).
Secret redaction (`kp-redact`) is built in here — invisible, fail-closed.

## 3. CVE — NVD decides; you never guess

One lookup per service+version seen in stages 1–2:

```bash
kp-cve-lookup --product openssh --version 9.6p1
kp-cve-lookup --product nginx --version 1.31.4
```

In the real run: OpenSSH → 20 CVEs (incl. CVE-2024-6387 regreSSHion, HIGH 8.1);
nginx 1.31.4 → zero (“no CVE found” — absence **is** the finding, not a gap).

## 4. Correlation (you, or the LLM at skill stage 4)

Per CVE: evidence (exact output line) → plausible exploitability → mitigation (evidence only;
“possibly mitigated, not confirmed” is honest).

## 5. Publish — envelope → three audiences

Write findings as a `security-finding` envelope (required keys:
`contract_version`, `kind: "security-finding"`, `sarif_version`, `producer`,
non-empty `findings`; per finding: `finding_id`, `rule_id`, `level`
`error|warning|note|none` = High/Medium/Low/Informational, `message`):

```bash
kp-publish --findings envelope.json --name lab-127 --audience all --format all
```

Produces dev/PMO/CISO × md/pdf/docx and prints paths. `--comment-to
pr|issue:OWNER/REPO#NUM` posts the condensed summary **only** with explicit approval
(`--dry-run` previews without posting). Legacy path (`kp-recon-export`, single MD)
only on explicit request — and its PDF needs `md2pdf-igeti`, absent in this tree.

## Optional

```bash
kp-health --mark-scan-ok                                   # record last successful scan
KP_NOTIFY_SIGNAL=1 kp-recon-export --target <name> --file r.md   # notify when done
[OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318] kp-otel --stage 1 -- kp-recon <target>  # OTLP span
```
