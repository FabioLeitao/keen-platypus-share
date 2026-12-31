# Deploy do Keen Platypus

**English:** [DEPLOY.md](DEPLOY.md)

Como **instalar e executar o KP na sua máquina**. Isto não é como implantar um *alvo* de scan, e
**não** é história de container/Kubernetes. O KP é um CLI de recon (TUI opcional), não um serviço
de longa duração. Não há imagem Docker publicada nem chart Compose/Swarm/Helm neste repositório.

Referência de comandos: [USAGE.md](../USAGE.md) · [USAGE.pt_BR.md](../USAGE.pt_BR.md). Toolchains e
harness: [TECH_GUIDE.md](../TECH_GUIDE.md) · [TECH_GUIDE.pt_BR.md](../TECH_GUIDE.pt_BR.md).
Pacotes no host (nmap, zero, Ollama, …): [`SETUP.md`](../../SETUP.md). Permissões do diretório de
modelos Ollama no Linux: [TROUBLESHOOTING.md](../TROUBLESHOOTING.md) ·
[TROUBLESHOOTING.pt_BR.md](../TROUBLESHOOTING.pt_BR.md) (seção permissões do store Ollama).

---

## 1. Pré-requisitos

- Clone git de [DataBoar/keen-platypus](https://github.com/FabioLeitao/keen-platypus-share) (pipx instala

  de `./pywrap` nesse clone). Esta página cobre a compilação do código. Para os pacotes da 0.1.0,
  válidos a partir da publicação, veja [`SETUP.pt_BR.md`](../../SETUP.pt_BR.md#instalar-o-keen-platypus-010).

- Python ≥ 3.9 e [pipx](https://pipx.pypa.io/).
- Compiladores para os nativos que você vai chamar (ou artefatos de `./scripts/build-native-bins.sh` /

  payloads CI em `keen_platypus/payloads/<os>-<arch>/` quando existir wheel).

- Autorização para escanear **um** host de lab. O KP não torna isso legal.

---

## 2. Compilar nativos, depois pipx

Na raiz do repositório:

```bash
./scripts/build-native-bins.sh
pipx install ./pywrap
kp-health --help
kp-recon 127.0.0.1          # host único posicional; não é --help
kp-tui                      # TUI opcional
```

`pipx install ./pywrap` expõe cada entrada `[project.scripts]` em `pywrap/pyproject.toml`
(incluindo `kp-issue-triage`, `kp-license-check` e `kp-review-clj-tier0`). Após build no checkout,
o binário da TUI é `./tui/kp-tui` (não existe `bin/kp-tui`); `kp-tui` via pipx continua válido.

Atualizar após `git pull`:

```bash
./scripts/build-native-bins.sh
pipx reinstall keen-platypus   # ou: pipx install ./pywrap --force
kp-harness-setup               # atualiza cópias de skills no harness
```

---

## 3. Checkout sem pipx

```bash
./scripts/build-native-bins.sh
./bin/kp-health --help
./bin/kp-recon 127.0.0.1
```

`bin/kp-recon` e os outros nomes de cutover são **Python** (`pywrap`). Falham se os nativos
estiverem ausentes.

---

## 4. Harness e skills (caminho de julgamento)

```bash
kp-harness-setup
# opcional: instalar zero/ollama/etc. ausentes
kp-harness-setup --install-deps          # TTY confirma; CI: acrescente --yes
export KP_HARNESS_CMD="${KP_HARNESS_CMD:-zero}"
```

Carregue `skills/security-recon` pelo harness (para `zero`: `zero skills add ./skills/security-recon`
como em `SETUP.md`). Não cole Hard rules num prompt cru e chame isso de skill.

---

## 5. Smoke

```bash
kp-health
kp-health --target 127.0.0.1 --port 443 --https   # se esse listener for seu
./scripts/check-all.sh --fast                     # desenvolvedores
```

Health verde **da sua máquina** não é permissão para escanear host de terceiros.

---

## 6. O que omitimos de propósito

- Docker / Compose / Swarm / Kubernetes
- Proxies reversos, terminação TLS para uma “API” do KP
- Volumes de config multi-tenant

Se o KP precisar de imagem no futuro, será uma issue nova — não uma seção implícita aqui.

---

## 7. Desinstalar

```bash
pipx uninstall keen-platypus
```

Nativos compilados em `go/`, `fpc/`, `rust/`, `tui/` ficam no clone até você apagar o diretório.
Cópias de skills no store do usuário são separadas (`kp-harness-setup` / docs do harness).
