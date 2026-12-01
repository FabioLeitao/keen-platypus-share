# Troubleshooting Keen Platypus

**Português (Brasil):** [TROUBLESHOOTING.pt_BR.md](TROUBLESHOOTING.pt_BR.md)

Short hints by **symptom**. Deeper install cookbooks: [`SETUP.md`](../SETUP.md) (*pair pending*).
Command reference: [USAGE.md](USAGE.md) · [USAGE.pt_BR.md](USAGE.pt_BR.md). Install of KP:
[deploy/DEPLOY.md](deploy/DEPLOY.md).

---

## Quick hints

| Symptom                                                | Check first                                                                                                                                             |
| -------                                                | -----------                                                                                                                                             |
| Shim: native binary not found                          | `./scripts/build-native-bins.sh` (or `go build .` in the crate). Same class of gap as CI `go-rewrite` before it built Go binaries.                      |
| `kp-passive-recon` / dumpcap permission                | Host **wireshark** group or `setcap` on **dumpcap** (not the zero sandbox). See section below.                                                          |
| `kp-recon` prints `REJEITADO`                          | Target is not a single host (CIDR, list, wildcard, empty).                                                                                              |
| `[!] nmap: timeout`                                    | Raise `KP_RECON_NMAP_TIMEOUT` (localhost full scans often need ~280s). Timeout is reported; it is not automatically a wrapper crash.                    |
| `[!] rdap:`                                            | Public RDAP lookup failed (network/HTTP). Stage 1 still runs nmap. Loopback/RFC1918 skip RDAP on purpose. `KP_RECON_RDAP=0` disables it.                |
| `[!] nmap não instalado` / `[!] timeout não instalado` | Install nmap and GNU `timeout`. Windows native may lack `timeout`; use a Unix-like env for Stage 1.                                                     |
| Stage 2 skips whatweb/nikto                            | Tool missing — expected skip, not a silent “clean host”.                                                                                                |
| NVD empty / HTTP errors                                | Rate limit without `NVD_API_KEY` (5 req/30s); stderr warns when the key is unset. HTTP 429 after retries is exit **3** and `lookup_status` `failed` or `partial`, not a clean empty list. Exit **0** with `lookup_status` `ok` and an empty list is a real zero. `--keyword` is unfiltered noise. |
| Layer A / `kp-stage45` exit 4                          | Empty harness stdout (shape check). Confirm skill loaded; see harness section.                                                                          |
| `kp-layer-a` exit 5                                    | Inference substrate refused the run (dead endpoint, or slots full). `kp-health --json`, block `inference`. See the local-model section.                  |
| `kp-health` skill stale                                | Run `kp-harness-setup` after editing `SKILL.md`.                                                                                                        |
| Install in CI hangs or silent                          | Non-TTY **must not** install. Pass `--yes` / `KP_INSTALL_CONFIRM=1` or skip.                                                                            |
| `kp-notify-webhook` / Signal exit 3                    | Missing `KP_WEBHOOK_URLS` or Signal env — loud by design.                                                                                               |
| TUI cannot resolve `bin/`                              | Set `KP_BIN` to the **absolute** path of the repo’s `bin/` (e.g. `/path/to/keen-platypus/bin`), or run `kp-tui` from a checkout where `tui/kp-tui` sits beside `../bin` with shims installed. No `~/Projects/...` or cwd `bin/` fallback. |
| TUI “lost” the rest of nmap                            | Panel **truncates** long output; full text was still produced by the wrapper. Launch with `./tui/kp-tui` (or pipx `kp-tui`) — there is no `bin/kp-tui`. |
| Phased review / external tier appears hung forever     | Prompts above ~64 KiB go through `kp-redact`; older KP builds could deadlock stdin before reading stdout. Update FPC `kpcommon` (`RunCaptureEx` / `RunCaptureStreamsEx`) and rebuild natives. |
| Ollama / `zero` “too slow”                             | `uptime`, `free -h`, `ollama ps`; close leftover `zero-review` tmux sessions. See local-model section.                                                  |
| FPC vs bash listing order                              | Directory iteration must be **sorted** (see below).                                                                                                     |
| `KP_HARNESS_TRANSPORT` invalid                         | Must be `acp` or `exec` exactly; anything else fails before the harness runs (phased tools and Layer A).                                                |
| External profile refused                               | Add `--allow-external-tier` or set `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1`; API key alone is not consent.                                                   |
| Sage configured but silent/embedded                    | Missing file, timeout, or Sage exit ≠ 0 → **embedded** fallback (expected). Ferret/Lynx are not wired.                                                  |
| Bats `git clone` exit 128 / `No space left on device` during `check-all --fast` | `/tmp` tmpfs full from bats clones + leftovers. `scripts/run-kp-tests.sh` runs the suite with `TMPDIR` in a directory of its own under `$HOME/.cache/bats-tmp` (or the caller's `BATS_TMPDIR`) and removes it; free `/tmp` if needed (`df -h /tmp`, remove stale `kp-*` dirs). See section below. |

---

## Hermetic bats and `/tmp` (tmpfs)

Several bats files (`kp_lint_only.bats`, helpers using `kp_clone_test_repo`) run `git clone` of the
full checkout under `${BATS_TEST_TMPDIR}`. Bats derives its temp dirs from `${TMPDIR:-/tmp}`, which on many Linux workstations
is a **tmpfs** sized to RAM (for example 16 GiB). A full `./scripts/check-all.sh --fast` can consume
most of that budget; the next clone fails with **git exit 128** and `No space left on device`. The
failing test name may mention **gofmt** or lint even though the real failure is **disk**, not formatting.

**Default (repo runner, keen-platypus#463):** bats 1.11 ignores `BATS_TMPDIR` from the environment
and sets it to `${TMPDIR:-/tmp}`, so the old `export BATS_TMPDIR=…` in `scripts/run-kp-tests.sh`
never took effect and the suite always wrote to `/tmp`. Now the script runs bats with `TMPDIR`,
`TMP` and `TEMP` pointing at a fresh directory of that run, created under `$HOME/.cache/bats-tmp`
(on disk), or under `BATS_TMPDIR` when the caller sets it (`scripts/ci-parity.sh` does). The
binaries under test see the same `TMPDIR`: that is the change in their environment, and the point —
whatever a test or a binary leaves there, under **any name**, fails the run with the list
(`kp_run_tmp_hygiene`, `scripts/lib/kp-tmp-hygiene.sh`), and the directory is always removed. The
one tolerated name is `kp-health-state` (a fixed path `test_helper.bash` recreates in every test),
declared only in that lib. A test that needs scratch space uses `BATS_TEST_TMPDIR` (or
`BATS_FILE_TMPDIR` in `setup_file`), which bats removes for it. Pre-push and `check-all` use that
script — you normally do not need to set anything.

**Manual / single-file runs:**

```bash
mkdir -p "$HOME/.cache/bats-tmp"
TMPDIR="$HOME/.cache/bats-tmp" bats tests/bats/kp_lint_only.bats
```

**If `/tmp` is still full:** inspect `df -h /tmp` and remove stale trees you own (for example
`/tmp/kp-main-check`, `/tmp/kp-lint-only-*`, `/tmp/kp-striker-*`). Do not delete unrelated system
files.

**Backlog (not implemented):** a `git worktree`-based helper in `test_helper.bash` to avoid full
clones on every lint test — tracked in `docs/plans/PLANS_TODO.md` (developer lab backlog).

---

## Stage 1 transcript and rootless podman

`kp-recon` prints nmap on stdout and does not write `--nmap-output`. Save it with `tee` (or a redirect) and pass that file to `kp-vuln-scan` and `kp-template-scan`. A pipe (`kp-recon TARGET | kp-vuln-scan TARGET`) also works. With neither, stderr names the fallback and the scan uses the ten default web ports.

A rootless podman container IP is not routed from the host. Run the same single-target command inside `podman unshare --rootless-netns`. That does not allow a second target, a CIDR, or a list.

## Python shim vs missing native

After #138, `bin/kp-recon` is a Python dispatcher. If `go/kp-recon/kp-recon` (or the pipx
payload) is missing, the process **does not** fall back to bash and **does not** print
`REJEITADO` for a bad target. You get a missing-binary error instead.

Fix: build the native, then retry. `KP_NATIVE_BIN` points at an explicit file.

---

## kp-passive-recon (tshark capture privilege)

`kp-passive-recon` is a **direct** `tshark` wrapper (issue #167 / #77 Nível 2). It does **not**
run inside `zero`. The harness sandbox has no `CAP_NET_RAW`; capture capability is a **host**
fact.

On Linux you need `tshark` on `PATH` **and** one of:

1. Your user in group **`wireshark`** (Debian/Ubuntu: `sudo usermod -aG wireshark "$USER"`, then

   a new login), **or**

1. Capabilities on **dumpcap** (the helper tshark uses), for example:

   `sudo setcap cap_net_raw,cap_net_admin=eip "$(command -v dumpcap)"`

Then `dumpcap -D` / `tshark -D` should list interfaces without root. `kp-passive-recon` uses
`tshark -T fields` (never `-T json`: tshark JSON repeats `ip.addr` on loopback and naive
parsers reject the duplicate key). Optional packet cap is the positional `[count]`. Empty
capture is a **loud fail** (`0 packets captured`), not a silent skip. Override binary/timeout:
`KP_TSHARK_BIN`, `KP_PASSIVE_RECON_TIMEOUT_MS` (default 60000).

Related: SETUP.md §12 (`kp-vuln-scan --tshark-tls-verify`) uses the same host privilege; that
path **skips** TLS verify when capture is denied. `kp-passive-recon` **does not** skip.

---

## nmap timing

`kp-recon` wraps nmap with `timeout ${KP_RECON_NMAP_TIMEOUT:-60}s`. Busy localhost inventories
need a higher budget (`QUICKSTART.md` used **280**). The wrapper still redacts through
`kp-redact`. A timeout line on stdout is **evidence of the bound firing**, not proof the host is
empty — read whatever nmap emitted before the kill.

---

## NVD API

`bin/kp-cve-lookup` talks to `services.nvd.nist.gov`. Transient 403/429/5xx: wait, then retry
(agent rule: up to three attempts, then mark unverified). Optional `NVD_API_KEY` raises the
budget. Product+version (`--product` / `--version` or `--batch`) is the supported path; keyword
search is a fallback and is **not** version-scoped.

Never invent a CVE if the API returns none.

## CISA KEV

`kp-cve-lookup` does not download the CISA catalog. Membership comes from NVD `cisaExploitAdd` on
the CVE record already fetched, then from the pinned snapshot
`data/kev/known_exploited_vulnerabilities.json` (catalogVersion **2026.10.02**, released
**2026-10-02**, sha256 in `data/kev/PIN`). Set `KP_KEV_SNAPSHOT` only to replace that file. A
missing or corrupt snapshot leaves `in_kev` as `unknown`. `false` requires the verified snapshot
and an omitted CVE. A CVE outside the KEV catalog is not proof that nobody is exploiting it.

---

## Local model and harness timeouts

Before declaring Ollama or `zero` broken:

1. `uptime` and `free -h` — leftover builds or `zero-review` sessions inflate load (documented

   drop from ~10 to ~1.5 load average after closing dangling sessions).

1. `kp-health --json` and read `inference` (`backend`, `model`, `num_ctx_loaded`,

   `reachable`, `notes`). ik_llama / llama-server on a local OpenAI-compat port:
   set `KP_OPENAI_BASE_URL` (or point `KP_OLLAMA_URL` at that base); expect
   `backend: openai-compat` even when `ollama list` fails — that CLI line is
   **info**, not a false “substrate down”. `reachable: null` means the URL was
   not on loopback/private (no hidden egress; #261). `ollama ps` is the same
   facts when you want them in the Ollama CLI. `kp-layer-a` exit **5** is that refusal:
   the endpoint is dead, or `slots_busy` is at least `slots_total` (stderr
   `inference slots full`). Read `reachable`, `slots_busy`, `slots_total`, and
   `num_ctx_loaded` in the `inference` object, free a slot or point the backend
   at a reachable local endpoint, then rerun. `num_ctx_loaded: null` is a stderr
   warning only; the harness still runs and the process exits 0.

1. Model quirks. KP has no HTTP model client any more: every call goes through the harness, where the reasoning

   control is the `effort` field of a matrix row. `lfm2.5:latest` is a thinking model: it ignores `think:false` and
   `reasoning_effort:"none"` on `/v1` and on native `/api/chat`, and leaks raw `<think>` into `content`.
   `qwen3.5:9b` honors `reasoning_effort` `none` on `/v1` (see the
   [#212](https://github.com/FabioLeitao/keen-platypus-share/issues/212) thread).

1. `ZERO_RESPONSE_HEADER_TIMEOUT=300s` (or equivalent) can wait the full window and still get

   **no** completion on constrained CPU — that can be hardware, not a KP bug
   ([OPERATOR_PLAYBOOK.md](OPERATOR_PLAYBOOK.md)).

Layer A must go through `KP_HARNESS_CMD`, not a hand-rolled Ollama HTTP client
(`kp-validate-phased` now goes through the harness, but it is still a spike, not Stage 4.5).

### Ollama model store permissions (Linux package install)

*Context: keen-platypus#247 — alternate local backends (for example ik_llama.cpp serving
OpenAI-compatible APIs) may need to **read** GGUF blobs under the system Ollama layout.*

On some Linux installs the directories below are created `700` `ollama:ollama`. Members of the
`ollama` group then **cannot** traverse or read the tree, so a non-`ollama` user in that group
still gets permission denied when pointing another server at the same files.

Typical paths (adjust if your package uses a different layout):

- `/usr/share/ollama`
- `/usr/share/ollama/.ollama`
- `/usr/share/ollama/.ollama/models`

**Fix (operator, requires sudo):** grant group traverse/read on all three levels:

```bash
sudo chmod 750 /usr/share/ollama
sudo chmod 750 /usr/share/ollama/.ollama
sudo chmod 750 /usr/share/ollama/.ollama/models
```

**Security trade-off:** any user in the `ollama` group can read model blobs on disk (weights are
not secret in most lab setups, but this is wider than `700` owner-only). Do not expose the host
Ollama HTTP port to the network without a separate decision.

**Verify:**

```bash
groups    # must include ollama if you rely on group read
namei -l /usr/share/ollama/.ollama/models
test -r /usr/share/ollama/.ollama/models && echo "readable"
```

Future `kp-health` checks may assert this layout (#247); today only manual verification applies.

Sandbox: `zero` 0.8.0 with `network=deny` **blocks** recon unless the call grants network.
`gh` inside the sandbox may be denied `~/.config/gh/hosts.yml`. That is harness policy, not a
missing CVE.

---

## TUI panel overflow

The TUI keeps a **fixed-height** evidence panel. `truncateForPanel` cuts extra lines and states
the **real** total. It does not rewrite kept lines. Scroll is not a full pager: use the CLI and
`tee` if you need the complete nmap/nikto dump.

Judgment key is **`j`** (not `down` — `j` is also used on the mission picker as “move down”).
After a target is set, `j` is judge; `down`/`k` move the finding list.

Stage 5: only **`S`** starts `kp-deep-test`. Arrows never fire it.

---

## FPC directory order (`FindFirst`)

FPC `FindFirst`/`FindNext` does **not** sort. Early `kp-health` listed `bin/*` in raw filesystem
order, unlike bash `for tool in "$BINDIR"/*`. That broke parity tests. `ProbeBins` now sorts via
`TStringList.Sorted` (`fpc/common/kphealth.pas`).

Any future FPC port that iterates a directory must **sort explicitly** to match bash glob order.

---

## FPC and static HTTPS

Do not try to static-link HTTPS in FPC for notify. `opensslsockets` + `-Xt` fails
(`undefined reference to '_DYNAMIC'`). Use `kp-notify-webhook` (Rust/rustls). FPC locals stay
dynamically linked — [TECH_GUIDE.md](TECH_GUIDE.md) §7.

---

## Dependency install (`kpinstall`)

| Situation             | What you should see                                           |
| ---------             | -------------------                                           |
| Interactive TTY       | `[s/N]` before winget/brew/apt/…                              |
| CI / piped stdin      | Failure + instruction unless `--yes` / `KP_INSTALL_CONFIRM=1` |
| No known package path | Failure + `SETUP.md` (not a silent skip)                      |
| User vs root          | User-local prefix first; sudo/doas only as fallback           |

If a manager is missing or elevation is denied, that is an expected new failure class after
#138 — fix the manager/session, then rerun with an explicit `--yes` in automation.

---

## Platform maturity

| OS                    | What “works” means today                                                        |
| --                    | ------------------------                                                        |
| Linux, macOS, Windows | CI **host-run** smoke for natives; Linux also has the hermetic bats suite       |
| FreeBSD, Solaris      | Cross-compile + `file(1)` evidence only — **do not** treat as runtime-certified |

If something fails only on FreeBSD/Solaris, treat it as unverified runtime until a host run
exists — not as a silent “upstream said it compiles, so KP is fine”.

---

## Sage / Ferret / Latent Lynx

**Sage** (`bin/kp-sage-triage`): if `KP_SAGE_ENDPOINT` and `KP_SAGE_LICENSE_JWT_FILE` are both
set and the license path exists, KP runs the `kp-license-check` pre-flight (embedded hybrid
anchor and grant `keen-platypus`) and then tries `KP_SAGE_BIN` (default `sage`) with
`KP_SAGE_TIMEOUT` (default 10s, set 2026-10-06: five cold runs after sage-remora `83a21a8`
released the agent pool, max 2.576s, twice that max rounded up to the next multiple of 10).
Only the JWT path is bridged (`SAGE_LICENSE_JWT_FILE`, when the
caller left it empty). KP never sets a public key; Sage Remora verifies with its own embedded
anchor (sage-remora#74). Failure, timeout, or empty stdout → JSON with
`triage_source=embedded` and a label that Sage was unavailable — **not** a hard error, **not** a
block on `S` in the TUI. Unset env → embedded immediately; the Sage binary is not started.

**Ferret** and **Latent Lynx** have architecture decisions only. Extra env vars for those
products are ignored by KP today. See [USAGE.md](USAGE.md) §7.

`bin/kp-deep-test` talks to local `strix` only.

---

## Still stuck

1. Reproduce with the **exact** wrapper (never a hand-built nmap line).
1. Capture exit code and stdout/stderr.
1. For agent sessions: three attempts, then **unverified** — [AGENTS.md](../AGENTS.md).
