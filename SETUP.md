# Keen Platypus setup

**Português (Brasil):** [SETUP.pt_BR.md](SETUP.pt_BR.md)

This guide installs and validates the toolchain used by Keen Platypus. It is the deliverable for
issue #7 (dev repo issues #7).

## Format decision

The first phase is pure documentation, not a meta-wrapper. The set mixes `zero` binaries, a
potentially large local model, distribution tools, PowerShell modules, and recon tools that are
naturally Unix-first. A single wrapper would have to decide distro, permissions, Ollama service,
GPU, Node version, and update policy; that would increase the risk of overwriting existing
installations or installing components outside the authorized scope.

This guide is deliberately idempotent in the operational sense: each section starts with a check
(`command -v`, `--version`, or `ollama list`) and installation commands can be skipped when the
component is already present. A future second phase may turn these steps into a doctor/installer
per backend, with dry-run and explicit approval per package.

### Harness and provider are replaceable choices

`zero` is the current practical recommendation because it is available and validated in the
ecosystem, but it is not an architectural requirement of Keen Platypus. KP defines mission,
evidence, and doctrine; the chosen harness provides session, model, and capabilities. BYO-LLM
includes a paid provider via harness authentication — OpenAI, Anthropic, OpenRouter, HuggingFace,
or another compatible provider — in addition to local Ollama. The client/operator must revalidate
the chosen combination; this documentation does not implement support for another harness.

## License (`kp-license-check`)

The release binary only verifies the JWT against the embedded anchor. `-ed25519-pub`, `-mldsa-pub`,
and `KP_LICENSE_TEST_PUBKEY_OVERRIDE` are refused. That override exists only in a build with
`-tags licensetest`. `-h` states the same. Before Sage, KP runs the pre-flight `kp-license-check`
(embedded hybrid anchor and grant `keen-platypus`), passes only the JWT path (`SAGE_LICENSE_JWT_FILE`)
and never a public key. Sage Remora verifies with its embedded anchor since sage-remora#74. Usage and
architecture: [docs/USAGE.md](docs/USAGE.md) · [docs/USAGE.pt_BR.md](docs/USAGE.pt_BR.md) and
[docs/TECH_GUIDE.md](docs/TECH_GUIDE.md) · [docs/TECH_GUIDE.pt_BR.md](docs/TECH_GUIDE.pt_BR.md).

## Install Keen Platypus 0.10.1

Version 0.10.1 came out on 2026-12-31. To work from the source instead, see
[§3](#3-repository-skill-and-scripts).

Every channel needs **Python 3.9 or newer**. The Linux channels need x86_64 and **glibc 2.34 or
newer**; the FreeBSD package needs FreeBSD 15 on amd64. On Linux, check both first:

```bash
ldd --version | head -n 1
python3 --version
```

| Channel | For | Installs |
| ------- | --- | -------- |
| PyPI    | Any Linux that meets the requirements | A wheel with the compiled binaries. There is no sdist |
| deb     | Debian, Ubuntu, LMDE and WSL2 | Native package |
| rpm     | Fedora, RHEL family and WSL2 | Native package |
| Arch    | Arch Linux | Native package |
| xbps    | Void Linux with glibc | Native package |
| pkg     | FreeBSD 15 (amd64) | Native package |

The native packages install into `/usr/lib/keen-platypus`, with symlinks in `/usr/bin`. Use one
channel per machine: with two, `PATH` order decides which copy runs.

The source repository is private, so its GitHub Releases page is not a public download. The native
packages and their checksums are on the Releases page of the public snapshot,
<https://github.com/FabioLeitao/keen-platypus-share/releases>. The commands below assume that
you already downloaded the file for your system and checked its SHA-256. Replace each `<...>` with the
real file name.

### PyPI

```bash
pipx install 'keen-platypus==0.10.1'
```

Keep the version pin. The `0.0.0` on PyPI is a name placeholder with no program in it.

### deb (Debian, Ubuntu, LMDE)

```bash
sudo apt install ./<keen-platypus-0.10.1-file>.deb
```

### rpm (Fedora, RHEL family)

```bash
sudo dnf install ./<keen-platypus-0.10.1-file>.rpm
```

### Arch Linux

```bash
sudo pacman -U ./<keen-platypus-0.10.1-file>.pkg.tar.zst
```

### Void Linux (glibc)

Run this in the directory that holds the downloaded `.xbps` file:

```bash
xbps-rindex -a ./<keen-platypus-0.10.1-file>.xbps
sudo xbps-install --repository="$PWD" keen-platypus
```

### Windows, through WSL2 only

There is no native Windows package. Install a WSL2 distribution that meets the requirements, open it,
and follow the deb or the rpm steps inside it.

### FreeBSD 15 (amd64)

```bash
sudo pkg install ./keen-platypus-0.10.1.pkg
```

`kp-template-scan` refuses to scan on FreeBSD, because no nuclei hash is pinned for it. FreeBSD 14 is
not covered.

### Check the install

```bash
command -v kp-health
kp-health --help
```

The package brings KP only. The harness, the models and the external scanners come from the sections
below.

### Not available in 0.10.1

- Alpine and Void musl: planned for later.
- macOS (Homebrew): under study, with no date.
- Native Windows (MSI, winget): out of scope.

## Prerequisites and security scope

Use a lab machine or other target for which express authorization exists. Recon stages are limited
and do not authorize exploring, persisting, pivoting, or altering a target. Do not put tokens,
keys, private reports, or target data in this repository.

The companion tools below are documented for Linux (Ubuntu/Debian or Fedora/RHEL) and macOS. That does
not make KP itself available on macOS: 0.10.1 is packaged for Linux x86_64 and FreeBSD 15 amd64.
Windows can run `zero` and Ollama natively, but recon commands (`nmap`, `whatweb`, `nikto`) must
be installed in WSL2 Ubuntu to keep the same behavior as the scripts.

## 1. Recommended harness: `zero` and native companions

`zero` is published by the upstream `Twigpine/zero` project. The official release installer downloads the
platform artifact and matching `.sha256` before installing. On Linux it also copies, when present
in the release, `zero-linux-sandbox`, `zero-seccomp`, and the `helpers` directory; on Windows the
native package handles Windows companions. These files are auxiliaries from the same release and
must not be downloaded from ad hoc URLs.

**Supported minimum `0.13.0`; recommended `>= 0.14.0`** (operator decision, 2026-11-27). The
reference release is `v0.14.0`, linux-x64 artifact `zero-v0.14.0-linux-x64.tar.gz`, sha256
`978ef4cd3aea807cb28f98067b6971e130f53b074caa83c9d8509c26684d9573` (check with
`gh release view v0.14.0 --repo Twigpine/zero`). `kp-doctor` ignores build metadata after `+` and
rejects pre-releases; KP never downgrades a newer installed version. A development host may run a
build ahead of upstream (`0.14.0+up.0…rmodel.sbxcompanion.acphard.ustats` on 2026-11-27): the
suffix marks fork patches, not a public release. Pure upstream lacks `rmodel`, `acphard`,
`sbxcompanion` (source builds only) and `ustats`; see the full table in
[`docs/TECH_GUIDE.md`](docs/TECH_GUIDE.md#zero-version-and-fork-patches).

### Linux and macOS — verified release installer

The example pins the recommended release (`0.14.0`), which meets the supported minimum of
`0.13.0`. Change the version only after reviewing the release and its checksums:

```bash
ZERO_VERSION=0.14.0
curl --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/Twigpine/zero/v${ZERO_VERSION}/scripts/install.sh" \
  --output /tmp/zero-install.sh
chmod 700 /tmp/zero-install.sh
/tmp/zero-install.sh --version "${ZERO_VERSION}" --install-dir "$HOME/.local/bin"
rm -f /tmp/zero-install.sh
export PATH="$HOME/.local/bin:$PATH"
command -v zero
zero --version
```

The official script downloads `zero-v<version>-<platform>-<arch>` and the `.sha256` file, verifies
the checksum, and only then copies `zero` and available companions. If the machine already uses
Homebrew, the supported alternative is:

```bash
brew install Twigpine/homebrew-tap/zero
zero --version
```

Do not mix `brew upgrade zero` with the release installer in the same prefix. To diagnose the
sandbox without running a target, confirm only the binaries that exist:

```bash
command -v zero-linux-sandbox || true
command -v zero-seccomp || true
find "$HOME/.local/bin" -maxdepth 2 -type f -name 'zero*' -print 2>/dev/null
```

### Windows

Install Node.js LTS and `zero` via the native package, which downloads the matching Windows binary:

```powershell
winget install --id OpenJS.NodeJS.LTS --exact
winget install --id Git.Git --exact
npm install --global '@twigpine/zero@0.14.0'
zero --version
```

The release currently does not publish `windows-arm64`; on Windows ARM use the x64 variant under
emulation per the installer, or WSL2. Do not expect `zero-linux-sandbox` outside Linux.

## 2. Ollama and local model

### Ubuntu/Debian and Fedora/RHEL

The official Ollama installer is:

```bash
curl --fail --location --silent --show-error https://ollama.com/install.sh | sh
ollama --version
```

On a machine whose policy forbids piping a remote script, download the file, review it, and only
then run it:

```bash
curl --fail --location --silent --show-error https://ollama.com/install.sh --output /tmp/ollama-install.sh
less /tmp/ollama-install.sh
sh /tmp/ollama-install.sh
rm -f /tmp/ollama-install.sh
```

Start the service per distro (`sudo systemctl enable --now ollama` when the package created that
unit) and verify:

```bash
ollama list
```

### Model store permissions (Linux, alternate backends)

If you use another local server (for example **ik_llama.cpp**) that reads GGUFs from the Ollama
layout under `/usr/share/ollama`, check group permissions: `700 ollama:ollama` installs at all
three levels (`/usr/share/ollama`, `.ollama`, `models`) block even members of the `ollama` group.
Procedure, security trade-off, and verification: section *Ollama model store permissions* in
[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) · [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md).

### macOS and Windows

```bash
# macOS
brew install --cask ollama

# Windows PowerShell
winget install --id Ollama.Ollama --exact
```

Open the Ollama app/service before using the CLI. The default local endpoint is
`<http://127.0.0.1:1143>4`; do not expose it to the network without a separate security decision.

### Model used by Keen Platypus

The working model recorded for this beast is:

```text
qwen3.5:9b-gpu75
```

This local tag derives from `qwen3.5:9b`, Alibaba’s official model published in the Ollama registry
under Apache 2.0. Provenance was confirmed by the SHA-256 digest from the registry and the local
blob (`dec52a44569a2a25341c4e4d3fee25846eed4f6f0b936278e3a3c900bb99d37c`). It is not an
abliterated model; `huihui_ai/qwen3.5-abliterated:9b` belongs to METATRON, a different beast, and
is not the Keen Platypus base.

Provenance for this tag: `qwen3.5:9b` → `qwen35-9b-32k` → `qwen3.5:9b-gpu75`. The official source is
`qwen3.5:9b` in the Ollama registry (`library/qwen3.5`), publisher Alibaba, Apache 2.0 license. The
re-tag on 2026-09-08 records the KP GPU75 execution-tier/context variant; that chain and digest
must accompany any copy of the `Modelfile`.

If the working tag is published in the machine’s registry:

```bash
ollama pull qwen3.5:9b-gpu75
ollama run qwen3.5:9b-gpu75
```

To prepare only the official base:

```bash
ollama pull qwen3.5:9b
```

This repository does not recreate the name `qwen3.5:9b-gpu75`: its Modelfile/parameters belong to
the operator environment and must be supplied separately. Do not silently substitute another model.
Record the tag actually used in the report.

### Provenance rule for local tags

Every custom local Ollama tag must record where it came from in a comment in its `Modelfile` or in
a versioned `MODELS.md`: upstream reference, registry/repository, license when known, transformation
applied, and verification digest/date. Bash history or the local tag name are ephemeral evidence and
do not replace that persistent record.

### Re-evaluate the model on different hardware

When changing machine or provider, re-evaluate the configuration instead of assuming an observed
tier remains adequate. Use `whichllm` and `llmfit` as references to estimate model fit on available
hardware; then use `model-preflight` to test real tool-call behavior, not just declared metadata.
Record hardware, model/tag, provider, context, and test outcome. These tools are external evaluation
references and are not part of the pipeline and must not be brought into this repository.

### Observed tiers for decision-making

Real experiments against issue `latent-lynx#9` showed that process and capability are different
dimensions:

- `qwen3.5-9b`: best and consistent in tested layers; primary candidate for real judgment, always

  subject to verification;

- `granite4.2-3b`: recoverable with skill and always-on rules; suitable only when the verification

  contract is applied;

- `qwen3.5-4b-super-coder`: persistent fabrication even with the rules; not recommended for

  exploitability correlation or other real judgment.

Rules in `AGENTS.md` fix process failure; they do not turn an incapable model into a trustworthy
one. Record the tag actually used on each run and do not treat this table as a universal benchmark.

### No model tier is mandatory

No model listed in this document is a Keen Platypus requirement. `qwen3.5:9b-gpu75` and the other
tiers are only configurations that worked on the specific hardware tested (T14 Intel iGPU). Less
capable hardware may not run all of them; more capable hardware may run other models. BYO-LLM via
paid API — OpenAI, Anthropic, HuggingFace, OpenRouter, or any provider accepted by the chosen
harness — is also valid. The only requirement is to revalidate the configuration on the chosen
hardware and provider: more capacity does not guarantee, without testing, a 1:1 better outcome.
That hardware and provider portability follows doctrine already established by Herding Vicuna; it
is not a new Keen Platypus principle.

### Warning on `num_ctx` and RAM

Do not inherit `num_ctx` from an old preset without revalidating the real machine. A larger context
can produce RAM spikes and sustained load; `32768` was observed being reduced to `8192` for that
reason in a prior configuration. Before choosing Ollama context, check available RAM, model size,
and behavior under load; prefer a smaller validated value to a presumed high one. Record the
effective configuration with the run.

## 3. Repository skill and scripts

Clone the repository and install content into directories discovered by `zero`:

```bash
git clone git@github.com:DataBoar/keen-platypus.git
cd keen-platypus

# Local safety net (issue #84) — run right after cloning.
# Real data-boar incident: pre-commit never installed → green local tree,
# red CI. One idempotent command avoids relying on remembering manually.
chmod +x scripts/install-hooks.sh
./scripts/install-hooks.sh

mkdir -p "$HOME/.agents/skills/security-recon" "$HOME/.local/bin"
install -m 0644 skills/security-recon/SKILL.md \
  "$HOME/.agents/skills/security-recon/SKILL.md"
install -m 0755 bin/kp-recon bin/kp-vuln-scan bin/kp-cve-lookup \
  bin/kp-code-review bin/kp-recon-export bin/kp-cred-check bin/zero-review "$HOME/.local/bin/"
export PATH="$HOME/.local/bin:$PATH"

command -v kp-recon kp-vuln-scan kp-cve-lookup kp-code-review kp-recon-export kp-cred-check zero-review
test -r "$HOME/.agents/skills/security-recon/SKILL.md"
```

`zero` must discover `skills/security-recon/SKILL.md` through the user skills directory;
do not edit the versioned copy to insert credentials or a target. The scripts perform their own
validation and timeouts, but still require authorization for the stated target.

### TUI (`kp-tui`) and `KP_BIN`

The TUI resolves the `bin/` directory from `KP_BIN` when set (must be an **absolute** path) or from
`../bin` relative to the `kp-tui` executable when known shims are present. It does not fall back to
the operator’s `~/Projects/...` layout or to a cwd-relative `bin/` directory.

### Portable minimal environment (#229)

CI and `tests/bats/kp_portable_bin_resolution.bats` exercise `kp-health` and `kp-code-review` with
`env -i` plus only the variables below. The checkout path may be anywhere on disk; `HOME` points at an
empty temporary directory (no operator `~/.local/share/zero` layout). Invoke shims by **absolute**
path (`$KP_ROOT/bin/kp-health`, not a cwd-relative `./bin/...`).

| Variable                                       | Required                      | Role                                                                                                                        |
| --------                                       | --------                      | ----                                                                                                                        |
| `HOME`                                         | yes                           | Writable empty directory (state must not assume the operator’s home tree).                                                  |
| `PATH`                                         | yes                           | At minimum `/usr/bin:/bin` plus `tests/fixtures/bin-stubs` from the checkout (stubs for `zero`, `ollama`, `semgrep`, etc.). |
| `LANG` / `LC_ALL`                              | yes                           | e.g. `C.UTF-8` so `python3` dispatch works under `env -i`.                                                                  |
| `KP_BIN`                                       | recommended                   | Absolute path to the checkout’s `bin/` (TUI and FPC spawn helpers; shims still resolve the tree from their own path).       |
| `KP_HEALTH_STATE_DIR`                          | for `kp-health`               | Writable directory (avoids default `~/.local/share/kp-health`).                                                             |
| `KP_HEALTH_ZERO_SKILLS_LOCK`                   | for `kp-health`               | Path to a skills lock file or a non-existent path (see `kp_health.bats`).                                                   |
| `KP_SEMGREP_STUB_LOG` / `KP_SEMGREP_STUB_EXIT` | for hermetic `kp-code-review` | Same pattern as `tests/bats/kp_code_review_*.bats`.                                                                         |

Build FPC natives first: `./scripts/build-native-bins.sh`. Without them, the portable bats file
**skips** unless `KP_TEST_REQUIRE_NATIVES=1` (then the gate fails loudly — same contract as
`go/kpreview/strict_entrypoints_test.go`).

Optional manual check (not required for acceptance): run the same commands inside a minimal
container image with the checkout mounted read-only and the table above exported, e.g.

```bash
docker run --rm -v "$PWD:/kp:ro" -w /tmp debian:bookworm-slim bash -lc '
  apt-get update -qq && apt-get install -qq -y python3 ca-certificates >/dev/null
  export HOME=/tmp/kp-home LANG=C.UTF-8 LC_ALL=C.UTF-8
  mkdir -p "$HOME"
  export PATH="/usr/bin:/bin:/kp/tests/fixtures/bin-stubs"
  export KP_BIN=/kp/bin KP_HEALTH_STATE_DIR=/tmp/kp-health-state
  export KP_HEALTH_ZERO_SKILLS_LOCK=/tmp/no-skills.lock
  /kp/bin/kp-health --json
'
```

(Adjust the image and packages to match your lab policy; the hermetic bats gate is the authoritative
automated proof.)

### Git hooks (pre-commit and pre-push)

After `./scripts/install-hooks.sh`, `core.hooksPath` points at `.githooks/`. Run this once on
every clone (and again if hooks were never installed — a real incident produced a green local tree
and red CI when hooks were missing).

| Hook           | When         | What runs (staged-aware)                                                                                                                                                                                                                                                                                                                                                                                                                      | Typical time          |
| ----           | ----         | ------------------------                                                                                                                                                                                                                                                                                                                                                                                                                      | ------------          |
| **pre-commit** | `git commit` | Shellcheck on staged `bin/kp-*` / `scripts/*.sh`; if you staged Python → `ruff check` + `ruff format --check` + `bandit` on those paths; staged `.go` → `gofmt -l` on those paths; Markdown → markdown lint + docs guard tests; `docs/plans/` / `docs/adr/` / hub → plans drift + ADR index test; `docs/man/` or man generator → `check-man.sh`. Skips categories with nothing staged. Unsets `GIT_*` before checks (linked worktree safety). | ~2–15 s               |
| **pre-push**   | `git push`   | `./scripts/check-all.sh --fast` (shellcheck, Python guards, ruff, bandit, plans drift, hermetic bats, gitleaks, language rewrites, `scripts/ci-parity.sh`). Unsets `GIT_*` first.                                                                                                                                                                                                                                                             | see **Rituals** below |

Hooks block the commit or push on failure; they do not auto-fix (use `ruff format`, `python3 scripts/fix_markdown_sonar.py`, etc.). `./scripts/check-all.sh` also verifies hooks are installed (skipped when `CI=true`). Full `check-all` (no `--fast`) is required before opening or updating a PR; it stamps HEAD, and the pre-push hook then skips.

### Rituals (local gates)

Shared implementation: `scripts/lib/kp-gates.sh` (sourced by the pre-commit hook, `lint-only.sh`, and `check-all.sh`).

| Ritual                             | When                                                               | Scope                                                                                                                                                                                                                                                                                                                                                                                                                                                              | Typical time (this machine, 2026-09-26)                                                                                 |
| ------                             | ----                                                               | -----                                                                                                                                                                                                                                                                                                                                                                                                                                                              | ---------------------------------------                                                                                 |
| `./scripts/lint-only.sh`           | Any time; docs/style iterations                                    | Whole repo (read-only lint/docs gates, including `gofmt -l` on every `go/*/` module and `tui/`; `--staged` limits gofmt to staged `.go` paths)                                                                                                                                                                                                                                                                                                                     | ~3 s                                                                                                                    |
| **pre-commit** hook                | Automatic on `git commit`                                          | Staged files only                                                                                                                                                                                                                                                                                                                                                                                                                                                  | ~2–15 s                                                                                                                 |
| `./scripts/quick-test.sh <target>` | One failing test file                                              | Single `.bats` or `tests/test_*.py` / `pywrap/tests/test_*.py`                                                                                                                                                                                                                                                                                                                                                                                                     | Seconds (varies)                                                                                                        |
| `./scripts/check-all.sh --fast`    | Iteration loop and pre-push fallback (skips gates)                | Fast CI mirror (includes hermetic bats + rewrites + `scripts/ci-parity.sh`). Ci-parity reruns the go, fpcunit, and bats jobs on a PATH taken from `security.yml` and the Ubuntu 24.04 image, in a tree whose parent has no sibling checkout. `run-kp-tests.sh` runs bats with `TMPDIR` in a directory of its own under `$HOME/.cache/bats-tmp` (avoids filling `/tmp` tmpfs on full clones) and fails listing anything the suite leaves there (keen-platypus#463). | **~194 s** wall before ci-parity (`/usr/bin/time`, epic/docs-plans-sweep worktree); ci-parity adds the three jobs again |
| `./scripts/check-all.sh`           | **Before any PR** (full mirror)                                    | All workflow jobs                                                                                                                                                                                                                                                                                                                                                                                                                                                  | ~6+ min (Semgrep varies)                                                                                                |

`lint-only.sh` runs every gate to completion and exits non-zero if any failed (fix hints on stderr). `quick-test.sh` prints the last 15 lines of tool output plus exit code; optional `--filter REGEX` applies to bats targets only.

### Recommended `zero` session for missions

To open a review or recon session against an authorized repository/target, use the
`zero-review` wrapper instead of switching the provider manually. It verifies the tag exists,
unloads other loaded models before the switch, registers the verified Ollama provider, and opens
a `tmux` session with `remain-on-exit`, preserving the screen when the process ends. The response
timeout defaults to 300 seconds.

```bash
zero-review <model-tag> <worktree> ["optional initial prompt"]
zero-review qwen3.5:9b-gpu75 "$PWD" "Review this repository using the loaded KP skills."
tmux attach -t zero-review
```

Use only a worktree/target for which express authorization exists. Hardware, model, and provider
must be revalidated per the rules in this guide; the wrapper does not turn a session into
authorization to explore or alter the target.

## 4. System toolchain

### Ubuntu/Debian

Recon and base utilities:

```bash
sudo apt-get update
sudo apt-get install --no-install-recommends -y \
  ca-certificates curl git nodejs npm nmap whatweb nikto shellcheck pipx
python3 -m pipx ensurepath
```

Python/LLM and review tools:

```bash
pipx install ruff
pipx install semgrep
pipx install bandit
pipx install zizmor
```

PowerShell and PSScriptAnalyzer:

```bash
sudo apt-get update
sudo apt-get install -y wget apt-transport-https software-properties-common
. /etc/os-release
wget -q "https://packages.microsoft.com/config/ubuntu/${VERSION_ID}/packages-microsoft-prod.deb" \
  -O /tmp/packages-microsoft-prod.deb
sudo dpkg -i /tmp/packages-microsoft-prod.deb
rm -f /tmp/packages-microsoft-prod.deb
sudo apt-get update
sudo apt-get install -y powershell
pwsh -NoProfile -Command 'Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery'
```

On pure Debian, use the Microsoft repository matching the Debian version instead of the Ubuntu
path above; the remaining PowerShell commands are the same. Confirm the supported matrix in
PowerShell documentation before enabling an external repository.

### Fedora/RHEL

```bash
sudo dnf install -y ca-certificates curl git nodejs npm nmap whatweb nikto ShellCheck pipx
python3 -m pipx ensurepath
pipx install ruff
pipx install semgrep
pipx install bandit
pipx install zizmor
```

For PowerShell on Fedora/RHEL, enable the Microsoft repository for the system version per the
official matrix, then:

```bash
sudo dnf install -y powershell
pwsh -NoProfile -Command 'Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery'
```

If `whatweb` or `nikto` are not in the enabled distro repository, do not substitute a random
version: install them from the official distro package or run the recon toolchain in the
WSL/Ubuntu path documented above and record the absence in the diagnostic.

### macOS (Homebrew)

```bash
brew update
brew install ca-certificates curl git node nmap whatweb nikto shellcheck pipx
pipx ensurepath
pipx install ruff
pipx install semgrep
pipx install bandit
pipx install zizmor
brew install --cask powershell
pwsh -NoProfile -Command 'Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery'
```

### Windows + WSL2

On native Windows, install host components:

```powershell
winget install --id Git.Git --exact
winget install --id OpenJS.NodeJS.LTS --exact
winget install --id Ollama.Ollama --exact
winget install --id Microsoft.PowerShell --exact
```

For the recon and lint set, enable WSL2 Ubuntu and follow the Ubuntu/Debian sections entirely
inside WSL. In native PowerShell, install PSScriptAnalyzer with:

```powershell
Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery
Get-Module PSScriptAnalyzer -ListAvailable
```

## 4.1 IaC scanners for a complete `kp-code-security` run

`kp-code-security` plans `hadolint` when the inventory sees a Dockerfile, and plans `kics` and
`trivy` when it sees any infrastructure-as-code signal. Each adapter runs the binary it finds on
`PATH`. A Docker image under another name does not satisfy that lookup. Until the binary is
present, coverage stays `not_installed` and the run stays incomplete (exit 4). Install these only
when you want that coverage to complete.

`hadolint` publishes a static binary and `checksums.sha256` on
[GitHub releases](https://github.com/hadolint/hadolint/releases). The example below is tag
`v2.15.1` for `linux-x86_64`. Confirm the tag and the asset name on the release you use, then
check the checksum before installing:

```bash
mkdir -p "$HOME/.local/bin"
cd "$(mktemp -d)"
curl -fsSL -o hadolint-linux-x86_64 \
  https://github.com/hadolint/hadolint/releases/download/v2.15.1/hadolint-linux-x86_64
curl -fsSL -o checksums.sha256 \
  https://github.com/hadolint/hadolint/releases/download/v2.15.1/checksums.sha256
sha256sum -c checksums.sha256 --ignore-missing
install -m 0755 hadolint-linux-x86_64 "$HOME/.local/bin/hadolint"
hadolint --version
```

On macOS, `brew install hadolint` installs the same command.

KICS stopped publishing release binaries at version 1.5.2. The adapter needs a `kics` binary on
`PATH`, so build the current source
([install notes](https://docs.kics.io/latest/getting-started/)) and install that binary:

```bash
git clone --depth 1 https://github.com/Checkmarx/kics.git
cd kics
go mod vendor
make build
install -m 0755 bin/kics "$HOME/.local/bin/kics"
kics version
```

`trivy` has an official Debian/Ubuntu repository. Use the `generic` distribution
([install notes](https://trivy.dev/docs/latest/getting-started/installation/)):

```bash
sudo apt-get install wget gnupg
wget -qO - https://aquasecurity.github.io/trivy-repo/deb/public.key \
  | gpg --dearmor | sudo tee /usr/share/keyrings/trivy.gpg > /dev/null
echo "deb [signed-by=/usr/share/keyrings/trivy.gpg] https://aquasecurity.github.io/trivy-repo/deb generic main" \
  | sudo tee /etc/apt/sources.list.d/trivy.list
sudo apt-get update
sudo apt-get install trivy
trivy --version
```

On macOS, `brew install trivy` installs the same command. The adapter runs `trivy config` for
misconfiguration. It does not scan container images.

## 5. Final verification

Run without pointing at a real host first:

```bash
for command_name in zero ollama kp-recon kp-vuln-scan kp-cve-lookup kp-code-review kp-recon-export kp-cred-check \
  nmap curl nikto ruff semgrep bandit shellcheck zizmor; do
  command -v "$command_name" || printf 'MISSING: %s\n' "$command_name"
done

pwsh -NoProfile -Command 'Get-Module PSScriptAnalyzer -ListAvailable | Select-Object -First 1 Name,Version'
ollama list
```

Then validate scripts locally:

```bash
bash -n bin/kp-vuln-scan bin/kp-cve-lookup bin/kp-code-review bin/kp-recon-export \
  bin/kp-cred-check bin/kp-otel bin/kp-publish
shellcheck bin/kp-vuln-scan bin/kp-cve-lookup bin/kp-code-review bin/kp-recon-export \
  bin/kp-cred-check bin/kp-otel bin/kp-publish
./scripts/check-all.sh --fast
```

Man pages and Bash completion (issue #199; regenerate with `python3 scripts/render-kp-man.py`):

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs${MANPATH:+:$MANPATH}" man kp-recon
source contrib/bash-completion/keen-platypus
./scripts/check-man.sh
```

If `./scripts/install-hooks.sh` already ran, hooks run automatically — see **Git hooks** under
§3 for the pre-commit vs pre-push split.

Only then follow `skills/security-recon/SKILL.md`, which defines the flow, authorization limits,
and evidence required for each stage.

## 6. End-of-run Signal notification (opt-in, issue #55)

`bin/kp-notify-signal` notifies the operator at the end of a run via `signal-cli-rest-api`
(`POST {API}/v2/send` — `message`/`number`/`recipients`, HTTP 201 = delivered), the same
pattern as the operator’s `~/.local/bin/signal-alert.sh` (`signal-api` container cold-standby).

| Env var                | Role                                                                                                                                                                 | Default                            |
| ---                    | ---                                                                                                                                                                  | ---                                |
| `KP_SIGNAL_NUMBER`     | paired sender (**required**, BYO)                                                                                                                                    | — (without it: exit 3, no network) |
| `KP_SIGNAL_RECIPIENTS` | comma-separated recipients (**required**, BYO)                                                                                                                       | — (without it: exit 3, no network) |
| `KP_SIGNAL_API_URL`    | API base                                                                                                                                                             | `<http://127.0.0.1:808>0`          |
| `KP_SIGNAL_AUTOSTART`  | `=1` starts the `signal-api` container if the API is down. Bind **only** `127.0.0.1:8080` and image pinned by digest (`0.100@sha256:2399d449…`, not `:latest`; #186) | `0` (LOUD failure, exit 4)         |
| `KP_SIGNAL_TIMEOUT`    | POST timeout in seconds                                                                                                                                              | `15`                               |

Nothing is hardcoded: without both required vars the wrapper does not attempt network.
`bin/kp-recon-export` notifies only with explicit `KP_NOTIFY_SIGNAL=1` — and notification
failure never fails the export (warning on stderr, exit preserved).

```bash
KP_SIGNAL_NUMBER="+5500000000000" KP_SIGNAL_RECIPIENTS="+5511000000000" \
  kp-notify-signal --stage 4 "correlation complete, 3 CVEs"
KP_NOTIFY_SIGNAL=1 kp-recon-export --target <name> --file /tmp/recon-report.md
```

**Documented assumption:** the real `signal-alert.sh` lives on lab host `t14`,
unreachable from this machine (SSH timeout on 2025-09), so the wrapper was built
and tested against the standard `signal-cli-rest-api` interface (local mock validated
POST shape + 201). Revalidate against the real script before trusting in production.

## 7. Generic end-of-run webhook fan-out (opt-in, issue #56)

`bin/kp-notify-webhook` generalizes the section 6 pattern to N destinations: one `curl POST`
with a simple JSON payload per configured URL (Slack, Discord, custom endpoint) — fan-out.

| Env var                | Role                                                                                        | Default                            |
| ---                    | ---                                                                                         | ---                                |
| `KP_WEBHOOK_URLS`      | `http(s)` destinations, comma-separated (**required** unless file, BYO)                     | — (without it: exit 3, no network) |
| `KP_WEBHOOK_URLS_FILE` | file with one URL per line, `#` = comment (alternative — avoids secrets in the environment) | —                                  |
| `KP_WEBHOOK_TIMEOUT`   | POST timeout per destination, in seconds                                                    | `15`                               |

Single payload `{"text": ..., "content": ..., "source": "keen-platypus"}`
(`text` suits Slack incoming webhooks, `content` suits Discord webhooks;
custom endpoints read whichever field they need). Success = any 2xx per
destination; failure on ≥1 destination = exit 1. Only `http(s)` is accepted — other schemes are
ignored with a LOUD warning (counts as failure). The full URL is never printed
in logs (tokens live in the path) — only index + destination host.

Nothing is hardcoded: without configured destinations the wrapper does not attempt network.
`bin/kp-recon-export` notifies only with explicit `KP_NOTIFY_WEBHOOK=1` — and notification
failure never fails the export (warning on stderr, exit preserved).

```bash
KP_WEBHOOK_URLS="https://hooks.slack.com/services/T.../B.../...,https://discord.com/api/webhooks/..." \
  kp-notify-webhook --stage 4 "correlation complete, 3 CVEs"
KP_NOTIFY_WEBHOOK=1 kp-recon-export --target <name> --file /tmp/recon-report.md
```

## 8. Pipeline OTel instrumentation (opt-in, issue #57)

`bin/kp-otel` wraps any pipeline command without touching `zero`/Ollama —
same non-invasive pattern as `strix-otel`: generates a `scan.id` per execution
(`cat /proc/sys/kernel/random/uuid`, or external `KP_SCAN_ID` to correlate
runs) and exports a run span OTLP/HTTP+JSON (`POST {endpoint}/v1/traces`).

| Env var                                   | Role                                                                                                               | Default                            |
| ---                                       | ---                                                                                                                | ---                                |
| `OTEL_EXPORTER_OTLP_ENDPOINT`             | OTLP `http(s)` base (**required**, OTel standard)                                                                  | — (without it: exit 3, no network) |
| `KP_OTEL_ENDPOINT`                        | alternative when the OTel standard is not set                                                                      | —                                  |
| `OTEL_EXPORTER_OTLP_HEADERS`              | export headers, `k=v,k=v` (OTel standard; e.g. `Authorization` for HTTPS collector — values never logged)          | —                                  |
| `OTEL_EXPORTER_OTLP_CERTIFICATE`          | path to a PEM CA file for HTTPS collectors with a private CA (OTel standard; rustls does not read `SSL_CERT_FILE`) | —                                  |
| `KP_SCAN_ID`                              | external `scan.id` (nested run correlation)                                                                        | kernel uuid                        |
| `KP_OTEL_ENVIRONMENT` / `KP_OTEL_SERVICE` | environment / service.name on the span                                                                             | `kp-local` / `keen-platypus`       |
| `KP_OTEL_OPENLIT`                         | `=1` chains `openlit-instrument` on the target (**Python targets only** with supported LLM client)                 | `0`                                |
| `KP_OTEL_TIMEOUT`                         | export timeout in seconds                                                                                          | `10`                               |

The span carries `scan.id`, command basename (never full argv — avoids
leaking prompts to the collector), stage, exit code, and timestamps; exit ≠ 0 becomes
ERROR status. The exit code of `kp-otel` is always that of the wrapped command — export
failure never fails the run (warning on stderr). On the `KP_OTEL_OPENLIT=1` path,
`scan.id` is injected into openlit spans via `OPENLIT_CUSTOM_SPAN_ATTRIBUTES`
(pattern confirmed against real `strix-otel` in a T14 peer session); without
`openlit-instrument` on PATH, LOUD failure (exit 3).

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 kp-otel --stage 4 -- kp-recon-export --target <name> --file /tmp/recon-report.md
```

**Export is generic OTLP (protocol, not backend):** `kp-otel` does not know
Jaeger, Tempo, Loki, or Prometheus — it only speaks OTLP/HTTP to the configured
endpoint. Point at your own OTLP collector via env var (e.g. generic
collector behind HTTPS with auth):

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=https://otel-collector.example.com \
OTEL_EXPORTER_OTLP_HEADERS="Authorization=Bearer <token>" \
  kp-otel --stage 4 -- kp-recon-export --target <name> --file /tmp/recon-report.md
```

One endpoint feeds traces and — if the collector on the other side performs
fan-out — metrics/logs on its backends, with no per-backend code in `kp-otel`.
No separate Jaeger exporter: redundant with the generic OTLP pipeline above.

## 9. Built-in diagnostics + pre-scan liveness (issue #59)

`bin/kp-health` covers the two health checks that were missing from `bin/` (only scan scripts, no
diagnostics) — the diagnostic itself is FPC; `bin/kp-health` is a Python dispatcher (issue #138).
Substrate probes remain read-only except `--install-missing` (TTY s/N confirmation, or `--yes` /
`KP_INSTALL_CONFIRM=1`; never installs on CI/non-TTY without that). Prefers `~/.local` /
`winget --scope user` / Homebrew; apt/dnf/pacman only as privileged fallback. See
`fpc/common/kpinstall.pas`.

| Scope                         | What it checks                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| ---                           | ---                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Substrate (default)           | `zero` present + `--version`; `ollama list` up + model count; each repo `bin/*` executable (+ info if on PATH); last scan ok timestamp (`last-scan-ok` in `~/.local/share/kp-health`, via `--mark-scan-ok`)                                                                                                                                                                                                                                                                                                                                                                                |
| Target (`--target`)           | DNS + quick TCP connect (default 80+443, or `--port N`) + HEAD HTTP(S) with `--http`/`--https` — cheap pre-scan gate                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| Install (`--install-missing`) | If `zero`/`ollama` missing: user-local first (`~/.local/bin`, `npm --prefix ~/.local`, `winget --scope user`, brew). Privileged fallback: apt/dnf/pacman / official script. TTY asks s/N; CI/non-TTY fails without `--yes`. No path: fails and points to this file. `kp-harness-setup --install-deps` installs harness and repo skills. `grype` is offered when missing (brew package only; apt has none). `lynis`, `openscap-scanner`/`openscap`, and SCAP content (`ssg-base` or `scap-security-guide`) are offered only when `KP_HOST_POSTURE=1`. No downloaded script for those tools. |

Does not duplicate `kp-recon`: verified it runs `nmap -sV --open` (the heavy scan itself, no cheap
gate first) and `kp-vuln-scan` fires whatweb/curl/nikto directly — no light probe existed. Target
restricted to `[A-Za-z0-9._-]` (also neutralizes injection in the TCP probe). Exit 0 = all ok
(`info` does not fail), 1 = some fail, 2 = invalid usage. `--json` for machine consumption.

```bash
kp-health                                        # substrate
kp-health --target <host> --port 443 --https     # pre-scan gate
kp-health --mark-scan-ok                         # after a successful scan
kp-health --install-missing --dry-run            # shows chosen path, does not install
kp-health --install-missing                      # on TTY: asks s/N
kp-health --install-missing --yes                # explicit opt-in (also in CI)
kp-harness-setup --install-deps --yes            # zero (if needed) + repo skills
```

## 10. Multi-audience publishing via pandoc (issue #4, slice 1: templates)

`bin/kp-publish` takes the data-boar-sdk `security_finding` envelope (sdk#44 — common source, no
new format invented) and produces 3 variants: dev (technical, file:line or host:port, evidence,
NVD link when `rule_id` is CVE, verdict), PMO (executive summary + severity table + cited source
text, no invented prose) and CISO (GRC risk record with envelope lineage). Compiles MD→PDF/DOCX via
pandoc directly (same deterministic pattern as Carrion Crow: numbers/structure without AI, only
prose under contract from `message`/`evidence` fields). Severity = deterministic mapping from SARIF
`level` (error→High, warning→Medium, note→Low, none→Informational) — not CVSS calculation; CVSS
v3.1/FIRST enters upstream via `kp-cve-lookup`/NVD (Pentest Swarm AI inspiration,
operator-validated on #4). Envelope outside contract = exit 3 without rendering; pandoc
missing/failure = exit 1 LOUD (publishing is the job). Automatic PR/issue comment is slice 2:
`--comment-to pr|issue:OWNER/REPO#NUM` posts condensed summary (counts + table + MD paths, never
full reports) — ONLY with explicit flag, never automatic. `--dry-run` prints body without posting.
`gh` missing/unauth or post failure = exit 1 LOUD with artifacts preserved.

**Language: bash + embedded python3** (`kp-publish` still; `kp-health` is FPC + Python dispatcher).

```bash
kp-publish --findings envelope.json --name lab-127 --out-dir ./publish-out
kp-publish --findings envelope.json --audience ciso --format pdf
kp-publish --findings envelope.json --name lab-127 --format jsonl --out-dir ./publish-out
kp-publish --findings envelope.json --name lab-127 --comment-to pr:DataBoar/keen-platypus#71 --dry-run  # preview without posting
```

`--format jsonl` exports raw findings as JSON-lines (one object per line), independent of
`--audience`, for SIEM ingestion that tails a file (Wazuh via Logcollector with JSON decoder,
Elastic Filebeat, Splunk forwarder, etc.). KP only generates the `.jsonl`; SIEM configuration is
operator-side. Wazuh example (external reference — not managed by KP):

```xml
<!-- ossec.conf (client) -->
<localfile>
  <log_format>json</log_format>
  <location>/var/log/kp/findings.jsonl</location>
</localfile>
```

Wazuh built-in JSON decoder reads one object per line; flat fields (`finding_id`, `rule_id`,
`level`, `severity_label`, `message`, `target`, `tool`, `pipeline_stage`, `bestial`, `evidence`,
`observed_at`, `exported_at`) come directly from the `security_finding` envelope — no proprietary
SARIF→Wazuh translation.

## 11. Opt-in single-credential test (`kp-cred-check`, issue #73 Level 2)

`bin/kp-cred-check` sends **exactly one** HTTP POST with **one** user/password pair given
literally on the CLI — never wordlist, never scan, **never** part of `kp-vuln-scan` or the default
pipeline in `skills/security-recon/SKILL.md`.

Double authorization before network: mechanical validation (single target + literals without
comma/list/file) **and** explicit executor confirmation (`--confirmo-teste-unico` or
`KP_CRED_CHECK_CONFIRM=1`). Without confirmation: preview on stderr, **no** request, exit 1.

| Flag / env                          | Role                                              | Default                 |
| ---                                 | ---                                               | ---                     |
| `--target`                          | single host/IP (same validation as `kp-recon`)    | required                |
| `--path`                            | absolute login path (e.g. `/login`)               | required                |
| `--user` / `--password`             | single literal values on CLI                      | required                |
| `--user-field` / `--password-field` | POST field names                                  | `username` / `password` |
| `--allow-http`                      | uses `http://` (lab); without flag requires HTTPS | HTTPS                   |
| `--confirmo-teste-unico`            | executor confirmation                             | absent = preview only   |
| `KP_CRED_CHECK_CONFIRM=1`           | alternative to confirmation flag                  | —                       |
| `KP_CRED_CHECK_TIMEOUT`             | timeout for the single attempt (s)                | `30`                    |
| `KP_CRED_CHECK_AUDIT_FILE`          | append redacted `AUDIT:` line                     | —                       |

Network behavior: **one** `curl` POST attempt, **no** `-L` (no redirect follow). Exit **4** when
response indicates rate-limit/lockout (HTTP 429 or heuristic body) — distinct from exit 0 with
interpreted result. Output goes through `kp-redact`; `AUDIT:` line records `password_digest=`
(truncated sha256), never cleartext password.

```bash
kp-cred-check --target lab.example.com --path /login \
  --user operator --password '***' --confirmo-teste-unico --allow-http
```

Do **not** chain into export (`kp-recon-export` / `kp-publish`) without explicit operator request
— separate stage, opt-in, documented in the skill.

## 12. TLS verification via tshark (opt-in, issue #77 Level 1)

By default, `kp-vuln-scan` **does not** capture packets. Only with explicit opt-in:

```bash
kp-vuln-scan <target> --tshark-tls-verify [--nmap-output <file>]
# or: KP_VULN_SCAN_TSHARK=1 kp-vuln-scan <target>
```

- Narrow BPF (`host <target> and tcp port <port>`) — only traffic the scan itself opens.
- Requires `tshark` + capture permission (`CAP_NET_RAW` / `wireshark` group on Linux).
- The same host prerequisite applies to `kp-passive-recon` (Level 2, issue #167): `wireshark`

  group or `setcap` on **dumpcap**. Details in [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)
  · [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md).

- Compares handshake cipher/CN with `testssl.sh`/`sslyze`/openssl; temporary pcap is deleted.
- `KP_VULN_SCAN_TSHARK_CAPTURE_SEC` (default 10) limits capture duration per port.
- Never enable in run-all, Stage 2 default, or by auto-detect of installed `tshark` — see

  `skills/security-recon/SKILL.md` Stage 2c.
