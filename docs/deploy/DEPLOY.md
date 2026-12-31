# Deploy Keen Platypus

**Português (Brasil):** [DEPLOY.pt_BR.md](DEPLOY.pt_BR.md)

How to **install and run KP on your machine**. This is not how you deploy a scan *target*, and
it is **not** a container/Kubernetes story. KP is a recon CLI (optional TUI), not a long-running
service. There is no published Docker image and no Compose/Swarm/Helm chart in this repository.

Command reference: [USAGE.md](../USAGE.md). Toolchains and harness: [TECH_GUIDE.md](../TECH_GUIDE.md).
Host packages (nmap, zero, Ollama, …): [`SETUP.md`](../../SETUP.md). Linux Ollama model-store
permissions for alternate local backends: [TROUBLESHOOTING.md](../TROUBLESHOOTING.md) (§ Ollama model
store permissions).

---

## 1. Prerequisites

- Git clone of [DataBoar/keen-platypus](https://github.com/FabioLeitao/keen-platypus-share) (pipx installs

  from `./pywrap` in that clone). This page covers the source build. For the 0.1.0 packages, valid once
  published, see [`SETUP.md`](../../SETUP.md#install-keen-platypus-010).

- Python ≥ 3.9 and [pipx](https://pipx.pypa.io/).
- Compilers for the natives you will call (or artifacts from `./scripts/build-native-bins.sh` /

  CI payloads under `keen_platypus/payloads/<os>-<arch>/` when a wheel is built).

- Authorization to scan **one** lab host. KP will not make that legal.

---

## 2. Build natives, then pipx

From the repository root:

```bash
./scripts/build-native-bins.sh
pipx install ./pywrap
kp-health --help
kp-recon 127.0.0.1          # positional single host; not --help
kp-tui                      # optional TUI
```

`pipx install ./pywrap` exposes every `[project.scripts]` entry in `pywrap/pyproject.toml`
(including `kp-issue-triage`, `kp-license-check`, and `kp-review-clj-tier0`). After a checkout
build, the TUI binary is `./tui/kp-tui` (there is no `bin/kp-tui`); pipx `kp-tui` still works.

Upgrade after git pull:

```bash
./scripts/build-native-bins.sh
pipx reinstall keen-platypus   # or: pipx install ./pywrap --force
kp-harness-setup               # refresh harness skill copies
```

---

## 3. Checkout without pipx

```bash
./scripts/build-native-bins.sh
./bin/kp-health --help
./bin/kp-recon 127.0.0.1
```

`bin/kp-recon` and the other cutover names are **Python** (`pywrap`). They fail if natives are
missing.

---

## 4. Harness and skills (judgment path)

```bash
kp-harness-setup
# optional: install missing zero/ollama/etc.
kp-harness-setup --install-deps          # TTY confirms; CI: add --yes
export KP_HARNESS_CMD="${KP_HARNESS_CMD:-zero}"
```

Load `skills/security-recon` through the harness (for `zero`: `zero skills add ./skills/security-recon`
as in `SETUP.md`). Do not paste Hard rules into a raw prompt and call it the skill.

---

## 5. Smoke

```bash
kp-health
kp-health --target 127.0.0.1 --port 443 --https   # if that listener is yours
./scripts/check-all.sh --fast                     # developers
```

A green health check of **your box** is not permission to scan a third-party host.

---

## 6. What we deliberately omit

- Docker / Compose / Swarm / Kubernetes
- Reverse proxies, TLS termination for a KP “API”
- Multi-tenant config volumes

If KP later needs an image, that would be a new issue — not an implied section here.

---

## 7. Uninstall

```bash
pipx uninstall keen-platypus
```

Natives built in `go/`, `fpc/`, `rust/`, `tui/` stay in the clone until you delete the tree.
Harness skill copies under the user store are separate (`kp-harness-setup` / harness docs).
