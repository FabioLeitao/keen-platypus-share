# Manual pages and Bash completion (issue #199)

**Português (Brasil):** [README.pt_BR.md](README.pt_BR.md)

**Source of truth for flags:** `scripts/lib/kp_cli_surface.py` (must match
`pywrap/pyproject.toml` `[project.scripts]`).

**Regenerate:** `python3 scripts/render-kp-man.py`

**Validate:** `./scripts/check-man.sh` (also wired into `./scripts/check-all.sh`)

## man 1

Every pipx/console-script name has `docs/man/<name>.1`. No public CLI is omitted.

Discover locally:

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs:$MANPATH" man kp-recon
# or: man -l docs/man/kp-recon.1
```

`kp-vuln-scan(1)` documents the real target rule: **one hostname or IP**, no URL scheme,
port suffix, CIDR, wildcard, or list. That is documentation only (#199 does not change
validation code).

`kp-review(1)` is the phased ladder. A bare path is refused. `zero-review(1)` is retired
and exits 2. There is no single-prompt review (keen-platypus#390).

## man 7

| Page   | Why it exists                                                                                                                                                                                             |
| ----   | -------------                                                                                                                                                                                             |
| `kp.7` | Shared environment (`KP_NATIVE_BIN`, `KP_BIN`, `KP_REVIEW_ROOT`, `KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL`, and the tool variables that USAGE names in one line). Each `man1` ENVIRONMENT section points here. |

```bash
man -l docs/man/kp.7
```

## man 5

| Page           | Why it exists                                                                          |
| ----           | -------------                                                                          |
| `kp-license.5` | Real default path `$XDG_CONFIG_HOME/databoar/license.jwt` (FPC `CanonicalLicensePath`) |

**N/A — not invented:** there is no product-wide `kp.conf` / YAML config file in this repo.
Lynx uses `KP_LYNX_DB` (a sqlite path, not a documented on-disk schema we own). Do not add
man 5 pages for env-only knobs.

## Bash completion (comment on #199)

`contrib/bash-completion/keen-platypus`

```bash
source contrib/bash-completion/keen-platypus
```

Install (operator machine): copy or symlink into
`~/.local/share/bash-completion/completions/kp` (and other names) or
`/etc/bash_completion.d/`. Completes **flags and enumerated option values** (`diff`/`full`).
**Does not** complete hostnames, IPs, CIDR, or URL targets. Path flags (`--file`, existing
`--target` for white-box) use filename completion only.

See [SETUP.md](../../SETUP.md) (man/completion) and [USAGE.md](../USAGE.md).
