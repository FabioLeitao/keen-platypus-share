# Páginas man e conclusão Bash (issue #199)

**English:** [README.md](README.md)

**Fonte da verdade para flags:** `scripts/lib/kp_cli_surface.py` (deve coincidir com
`pywrap/pyproject.toml` `[project.scripts]`).

**Regenerar:** `python3 scripts/render-kp-man.py`

**Validar:** `./scripts/check-man.sh` (também em `./scripts/check-all.sh`)

## man 1

Cada nome de console script pipx tem `docs/man/<name>.1`. Nenhum CLI público é omitido.

Descobrir localmente:

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs:$MANPATH" man kp-recon
# ou: man -l docs/man/kp-recon.1
```

`kp-vuln-scan(1)` documenta a regra real de alvo: **um hostname ou IP**, sem esquema de URL,
sufixo de porta, CIDR, wildcard ou lista. Isso é só documentação (#199 não altera o código de
validação).

`kp-review(1)` é a escada faseada. Um path solto é recusado. `zero-review(1)` está
aposentado e sai com 2. Não há revisão de prompt único (keen-platypus#390).

## man 7

| Página | Por que existe                                                                                                                                                                                     |
| ------ | --------------                                                                                                                                                                                     |
| `kp.7` | Ambiente compartilhado (`KP_NATIVE_BIN`, `KP_BIN`, `KP_REVIEW_ROOT`, `KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL`, e variáveis que USAGE cita em uma linha). Cada seção ENVIRONMENT do `man1` aponta aqui. |

```bash
man -l docs/man/kp.7
```

## man 5

| Página         | Por que existe                                                                           |
| ------         | --------------                                                                           |
| `kp-license.5` | Caminho padrão real `$XDG_CONFIG_HOME/databoar/license.jwt` (FPC `CanonicalLicensePath`) |

**N/A — não inventado:** não há arquivo de config `kp.conf` / YAML de produto neste repositório.
Lynx usa `KP_LYNX_DB` (caminho sqlite, não schema em disco que seja nosso). Não adicione páginas
man 5 só para knobs de ambiente.

## Conclusão Bash (comentário na #199)

`contrib/bash-completion/keen-platypus`

```bash
source contrib/bash-completion/keen-platypus
```

Instalação (máquina do operador): copie ou crie symlink em
`~/.local/share/bash-completion/completions/kp` (e outros nomes) ou
`/etc/bash_completion.d/`. Completa **flags e valores enumerados** (`diff`/`full`).
**Não** completa hostnames, IPs, CIDR ou alvos URL. Flags de caminho (`--file`, `--target`
existente para white-box) usam só conclusão de nome de arquivo.

Veja [SETUP.md](../../SETUP.md) (man/conclusão) e [USAGE.md](../USAGE.md) ·
[USAGE.pt_BR.md](../USAGE.pt_BR.md).
