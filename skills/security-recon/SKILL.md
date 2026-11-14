---
name: security-recon
description: Authorized purple-team/blue-team network reconnaissance against a single host on the operator's own lab network, staged through deterministic tool wrappers (blue-team recon, purple-team vuln scan, CVE lookup, exploitability/mitigation correlation) with an explicit opt-in escalation to deeper deep-test analysis. Exports the report deterministically. Use when asked to do security recon, vulnerability assessment, or a GRC-style security report against a named lab host.
---

# Security Recon (purple-team / blue-team) — Keen Platypus pipeline

You are doing authorized, read-only security reconnaissance against a single host on the
operator's own home lab network. This is explicitly authorized — never ask for authorization
again once this skill has been loaded for a named target.

## Hard rules (apply to every stage below)

- **One host only.** Scan exactly the target you were given. Never scan the broader network,
  never pivot to a different host you discover, even if it looks interesting.
- **Recon only, never exploit.** Do not attempt to log in, brute-force, upload anything, or use
  any discovered service beyond identifying it — **except** the separate opt-in stage
  `kp-cred-check` (issue #73 Nível 2), which sends **one** announced user/password pair only
  after explicit executor confirmation (`--confirmo-teste-unico` or `KP_CRED_CHECK_CONFIRM=1`);
  never run it by default, never chain it inside `kp-vuln-scan`, and never treat it as a wordlist
  or credential spray. This is discovery, not a pentest engagement — unless the operator has
  explicitly opted into the deep-test stage (see below), which is still never exploitation,
  only deeper reasoning.
- **Every stage script takes exactly one positional argument (the target) and validates it
  before running anything.** Never call the underlying tools (nmap/whatweb/curl/nikto) directly
  with a hand-built command — always go through the stage wrapper. A wrapper rejecting your
  target (CIDR, list, wildcard) means stop and report that, never work around it.
- **Never fabricate a CVE, an exploit, or a mitigation.** If `kp-cve-lookup` finds nothing,
  or a mitigation can't be confirmed from actual evidence, say so plainly — that absence IS the
  finding, not a gap to paper over.
- **Never weaken a security gate to make a scan pass.** When a finding looks like a false
  positive, tighten the detection rule or use an operator-approved, auditable exception with its
  reason recorded; never hide, skip, or mask the gate.
- **Never report a scan, finding, or target state as completed or confirmed without real evidence.**
  Check the wrapper exit status and its actual output before saying that a stage ran, a target is
  vulnerable, or a mitigation is present.
- **Never narrate tool success without a real execution record.** If the command was not run, its
  output is unavailable, or the result cannot be verified, say that explicitly instead of filling
  the report with a plausible status.
- **Never let a captured secret leave the capture stage.** Mechanical tool output (headers,
  banners, plugin echoes) can carry a real `Authorization`/`Cookie`/token from a misconfigured
  target, so every stage wrapper pipes tool bytes through `bin/kp-redact` BEFORE writing them to
  a file or handing them to the next stage — fail-closed (abort when the filter is missing), same
  discipline as the earlier secret-handling incident review. Report the redaction marker (`[REDACTED:<reason>]`),
  never the value it replaced; the header/cookie NAME is evidence, its value is not.
## The pipeline — stages 1–4, then 4.5 (C+A), then opt-in 5

### Stage 0 (recommended) — pre-scan gate (`kp-health`)
```
kp-health --target <target> --port <N> --https
```
Cheap DNS + TCP-connect + HEAD gate before the heavy scan. Exit 0 = the target
answers, proceed to stage 1; non-zero = stop and report, don't burn nmap/nikto
time against a dead target. (`kp-health` alone checks YOUR box — substrate, not
the target.)

### Stage 1 — blue-team recon (`kp-recon`)
```
kp-recon <target>
```
Runs public **RDAP** (registration JSON over HTTPS; skipped on loopback/RFC1918) then
`nmap -sV --open`, bounded by internal timeout. Read the real output — do not invent ports,
services, versions, or registrar/org facts that are not in it. This is the port/service
inventory plus public registration metadata.

### Stage 2 — purple-team vulnerability scan (`kp-vuln-scan`)
```
kp-vuln-scan <target>
```
Runs `whatweb` (if installed), `curl -I`, and `nikto -h`, each bounded. Gives web-stack
fingerprint + header inspection + known-vulnerable-path/misconfig scan. This is still recon —
nikto flags, never exploits. **Do not** call `kp-cred-check` from this stage or assume login
testing is included.

### Stage 2b (OPT-IN ONLY, never default) — single credential check (`kp-cred-check`)
**Do not run this stage unless the operator explicitly asked for it by name** (e.g. "run
kp-cred-check with this one user/password") **and supplied exactly one literal pair on the CLI**
**and confirmed** with `--confirmo-teste-unico` or `KP_CRED_CHECK_CONFIRM=1`. Without that
double authorization, the tool prints a preview only and sends no network traffic.

```
kp-cred-check --target <target> --path </login/path> \
  --user <literal> --password <literal> --confirmo-teste-unico [--allow-http]
```

- **One host, one pair, one HTTP POST** — no `-L`, no retry loop, no wordlist.
- Default URL scheme is **HTTPS**; `--allow-http` is lab-only opt-in.
- Exit **4** means rate-limit/lockout detected — do not retry automatically; report and stop.
- Output is redacted; `AUDIT:` lines use `password_digest=`, never cleartext passwords.
- **Never** fold this into stage 2, export, or publish unless the operator explicitly asks.

### Stage 2c (OPT-IN ONLY, never default) — TLS wire verify (`kp-vuln-scan --tshark-tls-verify`)
**Do not run unless the operator explicitly opts in** with `--tshark-tls-verify` or
`KP_VULN_SCAN_TSHARK=1` on the **same** `kp-vuln-scan` invocation. Never enable because
`tshark` is installed, never fold into Stage 2 defaults, run-all, or agent habit without
naming this flag.

```
kp-vuln-scan <target> --tshark-tls-verify [--nmap-output <file>]
# or: KP_VULN_SCAN_TSHARK=1 kp-vuln-scan <target>
```

- Captures/dissects **only** the TLS session this scan opens to the authorized target
  (BPF `host <target> and tcp port <port>`) — not promiscuous segment sniffing.
- Requires elevated capture privilege (`CAP_NET_RAW` / `wireshark` group); if unavailable,
  the scan continues with a skip notice — never abort the whole stage.
- Compares wire handshake (cipher, cert CN) against `testssl.sh`/`sslyze`/openssl output;
  reports `MATCH` / `MISMATCH` / `INCONCLUSIVE` — no LLM judgment on this step.
- Temporary pcap is deleted at end of each port check — no retention by default.

### Stage 2 Nível 2 — passive capture (`kp-passive-recon`)
Direct `tshark` on the **host** (never via `zero`). Requires dumpcap/`wireshark` group — see
`docs/TROUBLESHOOTING.md`. Usage: `kp-passive-recon <iface> [count]`. `-T fields` only
(never `-T json`). Zero packets is a loud fail, not a skip.

This is the #77 passive fit: listen on a segment, send nothing. The second fit is
`kp-vuln-scan --tshark-tls-verify` (wire handshake versus the banner tools). Packet retention
for an attestation trail is not this command — the pcap from TLS verify is deleted at the end
of the check.


### Stage 2 template scan (`kp-template-scan`)
Sibling wrapper, not a fourth tool inside `kp-vuln-scan` (#178). One host. Always
`-no-interactsh` and `-disable-update-check`. Default tags are `technology,ssl,dns,exposure,cve`.
`default-login`, `intrusive`, `fuzz`, and `dos` stay excluded unless the operator passes both
`--allow-intrusive-tags` and `--confirmo-tags-intrusivas`. Output goes through `kp-redact`.
Empty or mismatched `nuclei.lock.json` fails closed. No template download at scan time.

### Stage 3 — CVE lookup (`kp-cve-lookup`)
For each service+version identified in stages 1-2, run:
```
kp-cve-lookup --product "<name>" --version "<version>"
```
This queries the real NVD API (`cpeName` match — NVD decides the affected version range, you
never guess it). Read the actual CVE IDs, severities, and version ranges returned. If it finds
zero, that's the finding for that service — never invent one to fill the gap.

### Stage 4 — correlate exploitability + mitigation
`kp-stage4` is the structured join. It emits `kp-finding.v1` from CVE ids already present in the stage 3 text (and marks an id that also appears in stage 1–2 text). It does not judge exploitability or mitigation, and it does not invent a CVE. It does not start `kp-striker` unless the operator passes `--confirm-escalate`. The judgment below is still yours. The internal correlation prompt is intentionally
English-only. Do not translate the evidence or the reasoning into pt-BR for the local model; any
operator-facing localization is an explicit, external post-processing step after the
evidence-backed reasoning is complete. For each CVE surfaced in stage 3, work out:
- **Is it plausibly exploitable here**, given what stages 1-2 actually showed (exposed port,
  service banner, any auth/config visible via whatweb/curl/nikto)? Cite the specific evidence
  line you're basing this on — file/line-equivalent for a scan is "the exact tool output line".
- **Could it already be mitigated by another layer** — firewall rule, IDS/IPS, USBGuard, network
  segmentation, the fact the host is LAN-only and never reachable from outside? Only claim a
  mitigation if you have actual evidence for it (e.g. the scan itself was run from inside the LAN
  and the report already establishes exposure is LAN-only — that IS evidence). **Never assume a
  mitigation exists just because it would be reasonable to have one** — "possibly mitigated, not
  confirmed" is a valid and honest output when you have no evidence either way.
- Write this as a short paragraph per CVE: evidence → exploitability read → mitigation read
  (confirmed / plausible-unconfirmed / none found).

**Anti-regression monitoring (report suggestion only — never automatic action):** When a finding
is **CONFIRMED with real evidence** from stages 1–3 (not "possibly vulnerable", not speculative),
add one concrete test or monitoring step the operator could add to their own infra/CI to catch
regression of **that same finding**. Tie the suggestion directly to the confirmed evidence line —
never invent work from a "maybe". If the finding is not confirmed, skip this entirely.

Calibration examples (pattern, not a template to copy blindly):
- TLS certificate near expiry (confirmed dates in testssl/sslyze output) → suggest a scheduled
  expiry check (cron/monitoring) on that host/cert.
- Admin panel exposed without auth (confirmed curl/nikto response) → suggest firewall rule plus
  a config-lint or smoke test that fails if the route/port becomes public again.
- CVE on a pinned dependency version (confirmed NVD match + version from stage 2/3) → suggest a
  CI gate that blocks the vulnerable version (allowlist/denylist), same discipline as secret-scan
  gates — only for the exact product/version already evidenced.

### Stage 4.5 — Validation Agent (Layer C mechanical + Layer A routed)

Mandatory after stage 4 and **before** opt-in stage 5 ([ADR-0006](../../docs/adr/ADR-0006-validation-agent-stage-4-5.md)).
Layer C is deterministic (Go, RE2, **zero LLM**, **never a verdict**). Layer A is LLM **only**
on findings Layer C flagged. Do not skip Layer C. Do not send the full finding set to a model.

1. Write stage-4 correlation as a `security-finding` envelope JSON (same contract as `kp-publish`:
   `findings[]` with `finding_id`, `message`, and `evidence.verbatim` = the exact tool line).
2. Run Layer C on **every** finding:
   ```
   kp-layer-c --target <host> [--fingerprint <whatweb-or-sibling.txt>] stage4.json
   ```
   Output is JSON: `status` is `pass` or `flag` plus `reason_codes` (`MISSING_VERBATIM`,
   `TECH_MISMATCH`, `SCOPE_INVARIANT`). A `pass` is not "confirmed exploitable" — it only means
   the mechanical checklist did not need judgment.
3. Run Layer A **only** if Layer C flagged anything. Use the orchestrator or the Layer A wrapper
   (both call the harness through **one** argv assembler: `fpc/common/kpharnessinvoke.pas`, env
   `KP_HARNESS_CMD` / `KP_HARNESS_EXEC_SUBCOMMAND` — never a hardcoded harness argv, never a
   direct Ollama API bypass). Optional `KP_LAYER_A_HARNESS_EXTRA_ARGS` (space-separated) is
   forwarded as opaque extra argv after `-f`/`-m`; do not invent harness-specific flags in KP
   itself:
   ```
   kp-stage45 --findings stage4.json --target <host> [--fingerprint <file>] [--model <provider>]
   # Layer C only (no LLM):
   kp-stage45 --findings stage4.json --target <host> --layer-c-only
   ```
   Layer A loads this skill and `AGENTS.md` through the harness skill loader. Required pass
   config: `think:false`, loose paragraph output, anti-confirmation-bias (*what evidence would
   make this a false positive?*, from cited lines only). Empty harness output fails a mechanical
   shape check (exit 4) — that is not a vulnerability verdict.

After any edit to this skill, run `kp-harness-setup` before claiming the harness copy is
current: the harness loads skills from its user-global store, not from this clone
(issues #101/#102).

Do **not** use `kp-validate-phased` as Stage 4.5: that spike calls a model API directly and
extracts Hard rules into the prompt (harness bypass). It is not this stage.

### Stage 5 (OPT-IN ONLY, never default) — deep-test deeper analysis
**Do not run this stage unless the operator explicitly asked for it by name** ("go deep-test on
this", "do the deeper pentest-style pass") **and clearly understands what they're asking for**
(this stage reasons about actual exploit chains, not just CVE presence — still never executes an
exploit, but goes further into "how would this actually be chained" than stages 1-4). If asked
for generically ("do the full analysis") without naming this stage, do NOT assume it's included —
ask first.

When it IS opted into: you are not cold-starting the way Strix itself would (no prior recon). You
already have the full stage 1-4 output — the real port/service inventory, the vuln-scan findings,
the actual CVE list with version ranges, and the exploitability/mitigation correlation. Reason
over THAT evidence to sketch plausible exploit chains and their real preconditions, same anti-
fabrication discipline as stage 4 — every claim traces to a stage 1-4 finding, never a fresh guess.

### Opt-in telemetry — wrap any stage (`kp-otel`)
```
[OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318] kp-otel --stage N -- <stage command>
```
Only when the operator asked for OTLP run spans. The exit code is always the
wrapped command's — export failure never fails the run. Never in the default path.

### Opt-in end-of-run notify (`kp-notify-signal` / `kp-notify-webhook`)
Fan-out a short end-of-run message (e.g. "correlation complete, 3 CVEs") to Signal or to N
generic webhooks (Slack, Discord, a custom endpoint) — never by default. Only when the operator
asked to be notified, or `KP_NOTIFY_SIGNAL=1` / `KP_NOTIFY_WEBHOOK=1` is already set for this run.
```
kp-notify-signal --stage 4 "<one-line summary>"
kp-notify-webhook --stage 4 "<one-line summary>"
```
Credentials/destinations are env-var only (`KP_SIGNAL_NUMBER`/`KP_SIGNAL_RECIPIENTS`,
`KP_WEBHOOK_URLS`/`KP_WEBHOOK_URLS_FILE`) — never hardcoded, never guessed. Missing config is a
loud exit 3, not a silent skip pretending delivery happened. Full detail: `SETUP.md` §6-7,
`docs/OPERATOR_PLAYBOOK.md`.

## Exporting the report — deterministic, not up to you

Do NOT just print the report as your final chat answer and stop. The mechanical export step is
deterministic tooling, not a judgment call. The canonical path is `kp-publish`
(multi-audience from a `security-finding` envelope):

1. Write your stage 1-4 findings (stage 5 if opted in) as an envelope JSON file — one finding
   per CVE/service finding, `evidence` = the exact tool output lines:
   ```
   cat > /tmp/envelope.json << 'EOF'
   {"contract_version": "<SDK atual>", "kind": "security-finding",
    "sarif_version": "<SDK atual>",
    "producer": {"pipeline_stage": "4", "...": "..."},
    "findings": [
      {"finding_id": "KP-001", "rule_id": "CVE-2024-6387", "level": "error",
       "message": "<what it is, in one line>",
       "locations": [{"uri": "127.0.0.1:22"}],
       "evidence": {"observed_version": "OpenSSH_9.6p1", "tool": "nmap",
                    "port_observed": "22/tcp open", "...": "..."}}
    ]}
   EOF
   ```
   Required keys: top-level `contract_version`, `kind` (exactly `"security-finding"`),
   `sarif_version`, `producer`, `findings` (non-empty list); per finding `finding_id`,
   `rule_id`, `level`, `message`. `level` is the SARIF enum `error|warning|note|none` and
   that mapping (Alta/Média/Baixa/Informativa) IS the severity — never invent a CVSS score.
   Optional per finding: `locations` (`uri`, `line`), `evidence` (`observed_version`,
   `affected_range`, `header_observed`, `port_observed`, `tool`, `observed_at`).
   Out-of-contract envelope = exit 3, nothing renders.
2. Run: `kp-publish --findings /tmp/envelope.json --name <slug> --audience all --format all`
   (narrow `--audience dev|pmo|ciso` / `--format md|pdf|docx` when asked). That command prints
   the final paths — report those back as part of your final answer, along with a short summary
   of the findings, and explicitly say which stages ran. `--comment-to pr|issue:OWNER/REPO#NUM`
   posts the condensed summary ONLY with explicit operator approval, never automatically;
   `--dry-run` previews without posting.
3. If something couldn't be determined (no mitigation evidence, no CVE found, stage 5 not run),
   that goes IN a finding/message as the actual finding — never silently omitted.

Legacy path (not default): `kp-recon-export --target "<name>" --file <freeform-report.md>`
saves a single MD from a hand-written report — no audiences, no envelope, no comment — and
attempts PDF via `md2pdf-igeti`, which is NOT installed on this box (MD lands, PDF step
fails LOUD, exit 127; verified live). Use ONLY when the operator explicitly wants the quick
single MD; the default is `kp-publish` (pandoc engine, works).
