# Setup do Keen Platypus

**English:** [SETUP.md](SETUP.md)

Este guia instala e valida o toolchain usado pelo Keen Platypus. Ele é a entrega da issue
#7 (dev repo issues #7).

## Decisão de formato

A primeira fase é documentação pura, não um meta-wrapper. O conjunto mistura binários do `zero`,
um modelo local potencialmente grande, ferramentas de distribuição, módulos PowerShell e
ferramentas de recon que são naturalmente Unix-first. Um wrapper único teria que decidir distro,
permissões, serviço Ollama, GPU, versão de Node e política de atualização; isso aumentaria o
risco de sobrescrever instalações existentes ou instalar componentes fora do escopo autorizado.

Este guia é deliberadamente idempotente no sentido operacional: cada seção começa com checagem
(`command -v`, `--version` ou `ollama list`) e os comandos de instalação podem ser pulados quando
o componente já estiver presente. Uma futura segunda fase pode transformar estes passos em um
doctor/installer por backend, com dry-run e aprovação explícita por pacote.

### Harness e provider são escolhas substituíveis

O `zero` é a recomendação prática atual porque está disponível e foi validado no ecossistema, mas
não é requisito arquitetural do Keen Platypus. O KP define missão, evidência e doutrina; o harness
escolhido fornece sessão, modelo e capacidades. BYO-LLM inclui provider pago via autenticação no
harness — OpenAI, Anthropic, OpenRouter, HuggingFace ou outro provider compatível — além do Ollama
local. O cliente/operador deve revalidar a combinação escolhida; esta documentação não implementa
suporte a outro harness.

## Licença (`kp-license-check`)

O binário de release só confere o JWT contra a âncora embutida. `-ed25519-pub`, `-mldsa-pub` e
`KP_LICENSE_TEST_PUBKEY_OVERRIDE` são recusados. Esse override existe só num build com
`-tags licensetest`. O `-h` diz o mesmo. Antes do Sage, o KP roda o pre-flight
`kp-license-check` (âncora híbrida embutida e grant `keen-platypus`), passa só o caminho do JWT
(`SAGE_LICENSE_JWT_FILE`) e nunca uma chave pública. O Sage Remora confere com a âncora embutida
dele desde sage-remora#74. Uso e arquitetura: [docs/USAGE.md](docs/USAGE.md) ·
[docs/USAGE.pt_BR.md](docs/USAGE.pt_BR.md) e [docs/TECH_GUIDE.md](docs/TECH_GUIDE.md) ·
[docs/TECH_GUIDE.pt_BR.md](docs/TECH_GUIDE.pt_BR.md).

## Instalar o Keen Platypus 0.10.1

A versão 0.10.1 saiu em 31/12/2026. Para trabalhar a partir do código, veja a
[§3](#3-skill-e-scripts-do-repositório).

Todos os canais exigem **Python 3.9 ou mais novo**. Os canais Linux exigem x86_64 e **glibc 2.34 ou
mais nova**; o pacote do FreeBSD exige FreeBSD 15 em amd64. No Linux, confira os dois antes:

```bash
ldd --version | head -n 1
python3 --version
```

| Canal | Para | Instala |
| ----- | ---- | ------- |
| PyPI  | Qualquer Linux que atenda aos requisitos | Um wheel com os binários compilados. Não há sdist |
| deb   | Debian, Ubuntu, LMDE e WSL2 | Pacote nativo |
| rpm   | Fedora, família RHEL e WSL2 | Pacote nativo |
| Arch  | Arch Linux | Pacote nativo |
| xbps  | Void Linux com glibc | Pacote nativo |
| pkg   | FreeBSD 15 (amd64) | Pacote nativo |

Os pacotes nativos instalam em `/usr/lib/keen-platypus`, com symlinks em `/usr/bin`. Use um canal por
máquina: com dois, a ordem do `PATH` decide qual cópia roda.

O repositório do código é privado, então a página de GitHub Releases dele não serve de download
público. Os pacotes nativos e os checksums estão na página de Releases do snapshot público,
<https://github.com/FabioLeitao/keen-platypus-share/releases>. Os comandos abaixo
supõem que você já baixou o arquivo do seu sistema e conferiu o SHA-256. Troque cada `<...>` pelo nome
real do arquivo.

### PyPI

```bash
pipx install 'keen-platypus==0.10.1'
```

Mantenha a versão fixada. A `0.0.0` no PyPI só reserva o nome e não traz programa nenhum.

### deb (Debian, Ubuntu, LMDE)

```bash
sudo apt install ./<arquivo-keen-platypus-0.10.1>.deb
```

### rpm (Fedora, família RHEL)

```bash
sudo dnf install ./<arquivo-keen-platypus-0.10.1>.rpm
```

### Arch Linux

```bash
sudo pacman -U ./<arquivo-keen-platypus-0.10.1>.pkg.tar.zst
```

### Void Linux (glibc)

Rode na pasta em que está o arquivo `.xbps` baixado:

```bash
xbps-rindex -a ./<arquivo-keen-platypus-0.10.1>.xbps
sudo xbps-install --repository="$PWD" keen-platypus
```

### Windows, só via WSL2

Não há pacote nativo para Windows. Instale uma distribuição WSL2 que atenda aos requisitos, abra-a e
siga nela os passos do deb ou do rpm.

### FreeBSD 15 (amd64)

```bash
sudo pkg install ./keen-platypus-0.10.1.pkg
```

O `kp-template-scan` recusa o scan no FreeBSD, porque não há hash do nuclei fixado para ele. O FreeBSD
14 não é coberto.

### Conferir a instalação

```bash
command -v kp-health
kp-health --help
```

O pacote traz só o KP. O harness, os modelos e os scanners externos vêm das seções abaixo.

### Fora da 0.10.1

- Alpine e Void musl: ficam para depois.
- macOS (Homebrew): em estudo, sem data.
- Windows nativo (MSI, winget): fora do escopo.

## Pré-requisitos e escopo de segurança

Use uma máquina de laboratório ou outro alvo para o qual exista autorização expressa. Os estágios
de recon são limitados e não autorizam explorar, persistir, pivotar ou alterar um alvo. Não
coloque tokens, chaves, relatórios privados ou dados de alvo neste repositório.

As ferramentas de apoio abaixo estão documentadas para Linux (Ubuntu/Debian ou Fedora/RHEL) e macOS.
Isso não torna o KP disponível no macOS: a 0.10.1 só tem pacote para Linux x86_64 e
FreeBSD 15 amd64.
Windows pode executar `zero` e Ollama nativamente, mas os comandos de recon (`nmap`, `whatweb`,
`nikto`) devem ser instalados no WSL2 Ubuntu para manter o mesmo comportamento dos scripts.

## 1. Harness recomendado: `zero` e companions nativos

O `zero` é publicado pelo upstream `Twigpine/zero`. A instalação oficial por release baixa o arquivo
da plataforma e o `.sha256` correspondente antes de instalar. No Linux, ela também copia, quando
presentes no release, `zero-linux-sandbox`, `zero-seccomp` e o diretório `helpers`; no Windows,
o pacote nativo trata os companions de Windows. Esses arquivos são auxiliares da mesma release,
não devem ser baixados de URLs avulsas.

**Mínimo suportado `0.13.0`; recomendado `>= 0.14.0`** (decisão do operador em 27/nov/2026). A
release de referência é `v0.14.0`, artefato linux-x64 `zero-v0.14.0-linux-x64.tar.gz`, sha256
`978ef4cd3aea807cb28f98067b6971e130f53b074caa83c9d8509c26684d9573` (confirme com
`gh release view v0.14.0 --repo Twigpine/zero`). O `kp-doctor` ignora metadado de build depois de
`+` e recusa pré-release; o KP nunca rebaixa uma versão superior instalada. Uma máquina de
desenvolvimento pode estar à frente do upstream (`0.14.0+up.0…rmodel.sbxcompanion.acphard.ustats`
em 27/nov/2026): o sufixo marca patches do fork, não uma release pública. O upstream puro não traz
`rmodel`, `acphard`, `sbxcompanion` (só build a partir do código) e `ustats`; veja a tabela completa
em [`docs/TECH_GUIDE.pt_BR.md`](docs/TECH_GUIDE.pt_BR.md#versão-do-zero-e-patches-do-fork).

### Linux e macOS — instalador de release verificado

O exemplo fixa a release recomendada (`0.14.0`), que atende ao mínimo suportado de `0.13.0`.
Troque a versão somente após revisar a release e seus checksums:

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

O script oficial baixa `zero-v<versão>-<plataforma>-<arquitetura>` e o arquivo `.sha256`,
verifica o checksum e só então copia `zero` e os companions disponíveis. Se a máquina já usa
Homebrew, a alternativa suportada é:

```bash
brew install Twigpine/homebrew-tap/zero
zero --version
```

Não misture `brew upgrade zero` com o instalador de release no mesmo prefixo. Para diagnosticar
o sandbox sem executar um alvo, confirme apenas os binários que existem:

```bash
command -v zero-linux-sandbox || true
command -v zero-seccomp || true
find "$HOME/.local/bin" -maxdepth 2 -type f -name 'zero*' -print 2>/dev/null
```

### Windows

Instale Node.js LTS e o `zero` pelo pacote nativo, que baixa o binário Windows correspondente:

```powershell
winget install --id OpenJS.NodeJS.LTS --exact
winget install --id Git.Git --exact
npm install --global '@twigpine/zero@0.14.0'
zero --version
```

O release atualmente não publica `windows-arm64`; em Windows ARM use a variante x64 sob
emulação, conforme o instalador, ou WSL2. Não espere `zero-linux-sandbox` fora do Linux.

## 2. Ollama e modelo local

### Ubuntu/Debian e Fedora/RHEL

O instalador oficial do Ollama é:

```bash
curl --fail --location --silent --show-error https://ollama.com/install.sh | sh
ollama --version
```

Em uma máquina com política que proíbe pipe de script remoto, baixe o arquivo, revise-o e só
depois execute-o:

```bash
curl --fail --location --silent --show-error https://ollama.com/install.sh --output /tmp/ollama-install.sh
less /tmp/ollama-install.sh
sh /tmp/ollama-install.sh
rm -f /tmp/ollama-install.sh
```

Inicie o serviço conforme a distro (`sudo systemctl enable --now ollama` quando o pacote criou
essa unidade) e confira:

```bash
ollama list
```

### Permissões do diretório de modelos (Linux, backends alternativos)

Se você usa outro servidor local (por exemplo **ik_llama.cpp**) que lê os GGUF do layout do
Ollama em `/usr/share/ollama`, confira permissões de grupo: instalações `700 ollama:ollama` nos
três níveis (`/usr/share/ollama`, `.ollama`, `models`) bloqueiam até membros do grupo `ollama`.
Procedimento, trade-off de segurança e verificação: seção *Ollama model store permissions* em
[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) · [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md).

### macOS e Windows

```bash
# macOS
brew install --cask ollama

# Windows PowerShell
winget install --id Ollama.Ollama --exact
```

Abra o aplicativo/serviço Ollama antes de usar a CLI. O endpoint padrão local é
`<http://127.0.0.1:1143>4`; ele não deve ser exposto à rede sem uma decisão de segurança separada.

### Modelo usado pelo Keen Platypus

O modelo de trabalho registrado para esta bestial é:

```text
qwen3.5:9b-gpu75
```

Esta tag local é derivada de `qwen3.5:9b`, o modelo oficial da Alibaba publicado no registry do
Ollama sob Apache 2.0. A proveniência foi confirmada pelo digest SHA-256 do registry e do blob
local (`dec52a44569a2a25341c4e4d3fee25846eed4f6f0b936278e3a3c900bb99d37c`). Não é um modelo
abliterated; `huihui_ai/qwen3.5-abliterated:9b` pertence ao METATRON, uma bestial diferente, e
não é base do Keen Platypus.

Proveniência desta tag: `qwen3.5:9b` → `qwen35-9b-32k` → `qwen3.5:9b-gpu75`. A origem oficial é
`qwen3.5:9b` no registry Ollama (`library/qwen3.5`), publisher Alibaba, licença Apache 2.0. O
re-tag foi feito em 2026-09-08 para registrar a variante de contexto/tier de execução GPU75 do KP;
essa cadeia e o digest devem acompanhar qualquer cópia do `Modelfile`.

Se a tag de trabalho estiver publicada no registry da máquina:

```bash
ollama pull qwen3.5:9b-gpu75
ollama run qwen3.5:9b-gpu75
```

Para preparar apenas a base oficial:

```bash
ollama pull qwen3.5:9b
```

O nome `qwen3.5:9b-gpu75` não é recriado por este repositório: seu Modelfile/parâmetros pertencem
ao ambiente do operador e devem ser fornecidos separadamente. Não substitua silenciosamente o
modelo por outro. Registre a tag efetivamente usada no relatório.

### Regra de proveniência para tags locais

Toda tag Ollama local customizada deve registrar de onde veio em um comentário do seu `Modelfile`
ou em um `MODELS.md` versionado: referência upstream, registry/repositório, licença quando
conhecida, transformação aplicada e digest/data de verificação. Bash history ou o nome da tag
local são evidência efêmera e não substituem esse registro persistente.

### Reavaliar o modelo em outro hardware

Ao mudar de máquina ou provider, reavalie a configuração em vez de assumir que um tier observado
continua adequado. Use `whichllm` e `llmfit` como referências para estimar o encaixe do modelo no
hardware disponível; depois use `model-preflight` para testar o comportamento real de tool-call,
não apenas metadata declarada. Registre hardware, modelo/tag, provider, contexto e resultado do
teste. Essas ferramentas são referências externas de avaliação e não fazem parte do pipeline nem
devem ser trazidas para este repositório.

### Tiers observados para decisão

Experimentos reais contra a issue `latent-lynx#9` mostraram que processo e capacidade são
dimensões diferentes:

- `qwen3.5-9b`: melhor e consistente nas camadas testadas; candidato principal para julgamento

  real, sempre sujeito a verificação;

- `granite4.2-3b`: resgatável com skill e regras sempre ativas; adequado apenas quando o contrato

  de verificação for aplicado;

- `qwen3.5-4b-super-coder`: fabricação persistente mesmo com as regras; não recomendado para

  correlação de explorabilidade ou outro julgamento real.

As regras em `AGENTS.md` corrigem falha de processo, não transformam um modelo incapaz em modelo
confiável. Registre a tag efetivamente usada em cada execução e não trate esta tabela como
benchmark universal.

### Nenhum tier de modelo é obrigatório

Nenhum modelo listado neste documento é requisito do Keen Platypus. `qwen3.5:9b-gpu75` e os
demais tiers são apenas configurações que funcionaram no hardware específico testado (iGPU Intel
do T14). Hardware menos capaz pode não executar todos eles; hardware mais capaz pode executar
outros modelos. BYO-LLM via API paga — OpenAI, Anthropic, HuggingFace, OpenRouter ou qualquer
provider aceito pelo harness escolhido — também é válido. A única exigência é revalidar a
configuração no hardware e
no provider escolhidos: mais capacidade não garante, sem teste, resultado melhor em relação 1:1.
Essa portabilidade de hardware e provider segue a doutrina já estabelecida pela Herding Vicuna;
não é um princípio novo do Keen Platypus.

### Aviso sobre `num_ctx` e RAM

Não herde `num_ctx` de um preset antigo sem revalidar a máquina real. Um contexto maior pode
produzir pico de RAM e carga sustentada; `32768` foi observado sendo reduzido para `8192` por esse
motivo em uma configuração anterior. Antes de escolher o contexto do Ollama, confira RAM
disponível, tamanho do modelo e comportamento sob carga; prefira um valor menor e validado a um
valor alto presumido. A configuração efetiva deve ser registrada junto da execução.

## 3. Skill e scripts do repositório

Clone o repositório e instale o conteúdo em diretórios descobertos pelo `zero`:

```bash
git clone git@github.com:DataBoar/keen-platypus.git
cd keen-platypus

# Rede de segurança local (issue #84) — faça logo após clonar.
# Incidente real no data-boar: pre-commit nunca instalado → árvore local verde,
# CI vermelho. Um comando idempotente evita depender de lembrar manualmente.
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

O `zero` precisa descobrir `skills/security-recon/SKILL.md` pelo diretório de skills do usuário;
não edite a cópia versionada para inserir credenciais ou um alvo. Os scripts fazem validação e
timeouts próprios, mas continuam exigindo autorização para o alvo informado.

### TUI (`kp-tui`) e `KP_BIN`

A TUI resolve o diretório `bin/` a partir de `KP_BIN` quando definido (caminho **absoluto**
obrigatório) ou de `../bin` em relação ao executável `kp-tui` quando shims conhecidos existem. Não
há fallback para o layout `~/Projects/...` do operador nem para um `bin/` relativo ao diretório de
trabalho atual.

### Ambiente mínimo portátil (#229)

O CI e `tests/bats/kp_portable_bin_resolution.bats` exercitam `kp-health` e `kp-code-review` com
`env -i` e somente as variáveis abaixo. O checkout pode estar em qualquer caminho; `HOME` aponta
para um diretório temporário vazio (sem o layout do operador em `~/.local/share/zero`). Invoque os
shims por caminho **absoluto** (`$KP_ROOT/bin/kp-health`, nunca `./bin/...` relativo ao cwd).

| Variável                                       | Obrigatória                     | Função                                                                                                                                      |
| --------                                       | -----------                     | ------                                                                                                                                      |
| `HOME`                                         | sim                             | Diretório vazio gravável (estado não pode depender da árvore home do operador).                                                             |
| `PATH`                                         | sim                             | No mínimo `/usr/bin:/bin` mais `tests/fixtures/bin-stubs` do checkout (stubs de `zero`, `ollama`, `semgrep`, etc.).                         |
| `LANG` / `LC_ALL`                              | sim                             | ex.: `C.UTF-8` para o dispatch `python3` sob `env -i`.                                                                                      |
| `KP_BIN`                                       | recomendada                     | Caminho absoluto do `bin/` do checkout (TUI e helpers FPC que disparam outros bins; os shims ainda resolvem a árvore pelo próprio caminho). |
| `KP_HEALTH_STATE_DIR`                          | para `kp-health`                | Diretório gravável (evita o padrão `~/.local/share/kp-health`).                                                                             |
| `KP_HEALTH_ZERO_SKILLS_LOCK`                   | para `kp-health`                | Caminho para o arquivo de lock de skills ou caminho inexistente (ver `kp_health.bats`).                                                     |
| `KP_SEMGREP_STUB_LOG` / `KP_SEMGREP_STUB_EXIT` | para `kp-code-review` hermético | Mesmo padrão de `tests/bats/kp_code_review_*.bats`.                                                                                         |

Compile os nativos FPC antes: `./scripts/build-native-bins.sh`. Sem eles, o bats portátil **pula** o
teste, exceto se `KP_TEST_REQUIRE_NATIVES=1` (aí o gate falha em voz alta — mesmo contrato de
`go/kpreview/strict_entrypoints_test.go`).

Verificação manual opcional (não exigida para aceite): rode os mesmos comandos em uma imagem de
container mínima com o checkout montado somente leitura e a tabela acima exportada, por exemplo:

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

(Ajuste imagem e pacotes à política do seu laboratório; o gate bats hermético é a prova automatizada
autoritativa.)

### Git hooks (pre-commit e pre-push)

Depois de `./scripts/install-hooks.sh`, `core.hooksPath` aponta para `.githooks/`. Rode uma vez
em cada clone (e de novo se os hooks nunca foram instalados — incidente real: árvore local verde
e CI vermelho).

| Hook           | Quando       | O que roda (por staged)                                                                                                                                                                                                                                                                                                                                                                                                          | Tempo típico           |
| ----           | ------       | -----------------------                                                                                                                                                                                                                                                                                                                                                                                                          | ------------           |
| **pre-commit** | `git commit` | Shellcheck em `bin/kp-*` / `scripts/*.sh` staged; Python staged → `ruff check` + `ruff format --check` + `bandit` nesses caminhos; `.go` staged → `gofmt -l` nesses caminhos; Markdown → lint + testes de guarda de docs; `docs/plans/` / `docs/adr/` / hub → drift de planos + índice ADR; `docs/man/` ou gerador → `check-man.sh`. Pula categorias sem staged. Remove `GIT_*` antes dos checks (segurança em worktree ligada). | ~2–15 s                |
| **pre-push**   | `git push`   | `./scripts/check-all.sh --fast` (shellcheck, guards Python, ruff, bandit, drift de planos, bats hermético, gitleaks, rewrites, `scripts/ci-parity.sh`). Remove `GIT_*` antes.                                                                                                                                                                                                                                                    | ver **Rituais** abaixo |

Os hooks bloqueiam commit ou push em falha; não auto-corrigem (use `ruff format`, `python3 scripts/fix_markdown_sonar.py`, etc.). `./scripts/check-all.sh` também verifica se os hooks estão instalados (pula com `CI=true`). O `check-all` completo (sem `--fast`) é obrigatório antes de abrir ou atualizar um PR; ele carimba o HEAD e aí o hook pre-push não repete.

### Rituais (gates locais)

Implementação compartilhada: `scripts/lib/kp-gates.sh` (carregado pelo hook pre-commit, `lint-only.sh` e `check-all.sh`).

| Ritual                           | Quando                                                                        | Escopo                                                                                                                                                                                                                                                                                                                                                      | Tempo típico (esta máquina, 2026-09-26)                                                                                          |
| ------                           | ------                                                                        | ------                                                                                                                                                                                                                                                                                                                                                      | ---------------------------------------                                                                                          |
| `./scripts/lint-only.sh`         | A qualquer momento; iterações de docs/estilo                                  | Repositório inteiro (gates lint/docs, só leitura, incluindo `gofmt -l` em cada módulo `go/*/` e `tui/`; `--staged` limita o gofmt aos `.go` staged)                                                                                                                                                                                                         | ~3 s                                                                                                                             |
| Hook **pre-commit**              | Automático no `git commit`                                                    | Só arquivos staged                                                                                                                                                                                                                                                                                                                                          | ~2–15 s                                                                                                                          |
| `./scripts/quick-test.sh <alvo>` | Um arquivo de teste falhando                                                  | Um `.bats` ou `tests/test_*.py` / `pywrap/tests/test_*.py`                                                                                                                                                                                                                                                                                                  | Segundos (varia)                                                                                                                 |
| `./scripts/check-all.sh --fast`  | Ciclo de iteração e reserva do hook pre-push (pula gates)                     | Espelho rápido do CI (inclui bats hermético + rewrites + `scripts/ci-parity.sh`). O ci-parity repete os jobs de go, fpcunit e bats num PATH tirado do `security.yml` e da imagem Ubuntu 24.04, numa árvore cujo pai não tem checkout irmão. Temp do Bats padrão em `$HOME/.cache/bats-tmp` via `run-kp-tests.sh` (evita encher tmpfs de `/tmp` nos clones). | **~194 s** de parede antes do ci-parity (`/usr/bin/time`, worktree epic/docs-plans-sweep); o ci-parity soma os três jobs de novo |
| `./scripts/check-all.sh`         | **Antes de todo PR** (espelho completo)                                       | Todos os jobs do workflow                                                                                                                                                                                                                                                                                                                                   | ~6+ min (Semgrep varia)                                                                                                          |

O `lint-only.sh` executa todos os gates até o fim e sai com código diferente de zero se algum falhar (dicas de correção no stderr). O `quick-test.sh` imprime as últimas 15 linhas da ferramenta mais o código de saída; `--filter REGEX` opcional só para alvos bats.

### Sessão `zero` recomendada para as missões

Para abrir uma sessão de review ou recon contra um repositório/alvo autorizado, use o wrapper
`zero-review` em vez de trocar o provider manualmente. Ele verifica que a tag existe, descarrega
outros modelos carregados antes da troca, registra o provider Ollama verificado e abre uma sessão
`tmux` com `remain-on-exit`, preservando a tela quando o processo termina. O timeout de resposta
fica em 300 segundos por padrão.

```bash
zero-review <model-tag> <worktree> ["prompt inicial opcional"]
zero-review qwen3.5:9b-gpu75 "$PWD" "Review this repository using the loaded KP skills."
tmux attach -t zero-review
```

Use somente um worktree/alvo para o qual exista autorização expressa. Hardware, modelo e provider
devem ser revalidados conforme as regras desta seção; o wrapper não transforma uma sessão em
autorização para exploração ou alteração do alvo.

## 4. Toolchain de sistema

### Ubuntu/Debian

Recon e utilitários base:

```bash
sudo apt-get update
sudo apt-get install --no-install-recommends -y \
  ca-certificates curl git nodejs npm nmap whatweb nikto shellcheck pipx
python3 -m pipx ensurepath
```

Ferramentas Python/LLM e revisão:

```bash
pipx install ruff
pipx install semgrep
pipx install bandit
pipx install zizmor
```

PowerShell e PSScriptAnalyzer:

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

Em Debian puro, use o repositório Microsoft correspondente à versão Debian em vez do caminho
Ubuntu acima; o restante do comando PowerShell é igual. Confirme a matriz suportada na
documentação do PowerShell antes de habilitar um repositório externo.

### Fedora/RHEL

```bash
sudo dnf install -y ca-certificates curl git nodejs npm nmap whatweb nikto ShellCheck pipx
python3 -m pipx ensurepath
pipx install ruff
pipx install semgrep
pipx install bandit
pipx install zizmor
```

Para PowerShell em Fedora/RHEL, habilite o repositório Microsoft da versão do sistema conforme
a matriz oficial e então:

```bash
sudo dnf install -y powershell
pwsh -NoProfile -Command 'Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery'
```

Se `whatweb` ou `nikto` não estiverem no repositório habilitado da distro, não substitua por uma
versão aleatória: instale-os pelo pacote oficial da distro ou execute o toolchain de recon no
WSL/Ubuntu documentado acima e registre a ausência no diagnóstico.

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

No Windows nativo, instale os componentes de host:

```powershell
winget install --id Git.Git --exact
winget install --id OpenJS.NodeJS.LTS --exact
winget install --id Ollama.Ollama --exact
winget install --id Microsoft.PowerShell --exact
```

Para o conjunto de recon e lint, habilite o WSL2 Ubuntu e siga integralmente as seções
Ubuntu/Debian dentro do WSL. No PowerShell nativo, instale PSScriptAnalyzer com:

```powershell
Install-Module PSScriptAnalyzer -Scope CurrentUser -Force -Repository PSGallery
Get-Module PSScriptAnalyzer -ListAvailable
```

## 4.1 Scanners de IaC para uma run completa de `kp-code-security`

O `kp-code-security` planeja `hadolint` quando o inventário vê um Dockerfile, e planeja `kics` e
`trivy` quando vê qualquer sinal de infraestrutura como código. Cada adaptador executa o binário
que encontra no `PATH`. Uma imagem Docker com outro nome não satisfaz essa busca. Enquanto o
binário não está presente, a cobertura permanece `not_installed` e a run permanece incompleta
(saída 4). Instale estes só quando quiser que essa cobertura complete.

O `hadolint` publica um binário estático e `checksums.sha256` nas
[releases do GitHub](https://github.com/hadolint/hadolint/releases). O exemplo abaixo é a tag
`v2.15.1` para `linux-x86_64`. Confirme a tag e o nome do asset na release que você usa, e confira
o checksum antes de instalar:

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

No macOS, `brew install hadolint` instala o mesmo comando.

O KICS deixou de publicar binários de release na versão 1.5.2. O adaptador precisa de um binário
`kics` no `PATH`, então compile o fonte atual
([notas de instalação](https://docs.kics.io/latest/getting-started/)) e instale esse binário:

```bash
git clone --depth 1 https://github.com/Checkmarx/kics.git
cd kics
go mod vendor
make build
install -m 0755 bin/kics "$HOME/.local/bin/kics"
kics version
```

O `trivy` tem um repositório oficial para Debian/Ubuntu. Use a distribuição `generic`
([notas de instalação](https://trivy.dev/docs/latest/getting-started/installation/)):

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

No macOS, `brew install trivy` instala o mesmo comando. O adaptador roda `trivy config` para
má configuração. Ele não varre imagens de contêiner.

## 5. Verificação final

Execute sem apontar para um host real primeiro:

```bash
for command_name in zero ollama kp-recon kp-vuln-scan kp-cve-lookup kp-code-review kp-recon-export kp-cred-check \
  nmap curl nikto ruff semgrep bandit shellcheck zizmor; do
  command -v "$command_name" || printf 'MISSING: %s\n' "$command_name"
done

pwsh -NoProfile -Command 'Get-Module PSScriptAnalyzer -ListAvailable | Select-Object -First 1 Name,Version'
ollama list
```

Depois valide os scripts localmente:

```bash
bash -n bin/kp-vuln-scan bin/kp-cve-lookup bin/kp-code-review bin/kp-recon-export \
  bin/kp-cred-check bin/kp-otel bin/kp-publish
shellcheck bin/kp-vuln-scan bin/kp-cve-lookup bin/kp-code-review bin/kp-recon-export \
  bin/kp-cred-check bin/kp-otel bin/kp-publish
./scripts/check-all.sh --fast
```

Manuais e completion Bash (issue #199; regenerar com `python3 scripts/render-kp-man.py`):

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs${MANPATH:+:$MANPATH}" man kp-recon
source contrib/bash-completion/keen-platypus
./scripts/check-man.sh
```

Se `./scripts/install-hooks.sh` já rodou, os hooks rodam automaticamente — veja **Git hooks** na
§3 para a divisão pre-commit vs pre-push.

Só então siga o `skills/security-recon/SKILL.md`, que define o fluxo, os limites de autorização e
as evidências exigidas para cada estágio.

## 6. Notificação fim-de-run via Signal (opt-in, issue #55)

`bin/kp-notify-signal` avisa o operador no fim de um run via `signal-cli-rest-api`
(`POST {API}/v2/send` — `message`/`number`/`recipients`, HTTP 201 = entregue), o mesmo
padrão do `~/.local/bin/signal-alert.sh` do operador (container `signal-api` cold-standby).

| Env var                | Papel                                                                                                                                                                        | Default                       |
| ---                    | ---                                                                                                                                                                          | ---                           |
| `KP_SIGNAL_NUMBER`     | remetente pareado (**obrigatório**, BYO)                                                                                                                                     | — (sem ele: exit 3, sem rede) |
| `KP_SIGNAL_RECIPIENTS` | destinatários, vírgula (**obrigatório**, BYO)                                                                                                                                | — (sem ele: exit 3, sem rede) |
| `KP_SIGNAL_API_URL`    | base da API                                                                                                                                                                  | `<http://127.0.0.1:808>0`     |
| `KP_SIGNAL_AUTOSTART`  | `=1` sobe o container `signal-api` se a API estiver fora do ar. Bind **somente** `127.0.0.1:8080` e imagem pinada por digest (`0.100@sha256:2399d449…`, não `:latest`; #186) | `0` (falha LOUD, exit 4)      |
| `KP_SIGNAL_TIMEOUT`    | timeout do POST em segundos                                                                                                                                                  | `15`                          |

Nada é hardcoded: sem as duas vars obrigatórias o wrapper nem tenta rede.
`bin/kp-recon-export` só notifica com `KP_NOTIFY_SIGNAL=1` explícito — e falha de
notificação nunca falha o export (aviso em stderr, exit preservado).

```bash
KP_SIGNAL_NUMBER="+5500000000000" KP_SIGNAL_RECIPIENTS="+5511000000000" \
  kp-notify-signal --stage 4 "correlação concluída, 3 CVEs"
KP_NOTIFY_SIGNAL=1 kp-recon-export --target <nome> --file /tmp/recon-report.md
```

**Suposição documentada:** o `signal-alert.sh` real vive no host lab `t14`,
inalcançável desta máquina (SSH timeout em 09/set), então o wrapper foi construído
e testado contra a interface padrão do `signal-cli-rest-api` (mock local validou o
shape do POST + 201). Revalidar contra o script real antes de confiar em produção.

## 7. Webhook fan-out genérico fim-de-run (opt-in, issue #56)

`bin/kp-notify-webhook` generaliza o padrão do §6 para N destinos: um `curl POST`
com payload JSON simples para cada URL configurada (Slack, Discord, endpoint
custom) — fan-out.

| Env var                | Papel                                                                                     | Default                       |
| ---                    | ---                                                                                       | ---                           |
| `KP_WEBHOOK_URLS`      | destinos `http(s)`, vírgula (**obrigatório** salvo arquivo, BYO)                          | — (sem ele: exit 3, sem rede) |
| `KP_WEBHOOK_URLS_FILE` | arquivo com uma URL por linha, `#` = comentário (alternativa — evita segredo no ambiente) | —                             |
| `KP_WEBHOOK_TIMEOUT`   | timeout do POST por destino, em segundos                                                  | `15`                          |

Payload único `{"text": ..., "content": ..., "source": "keen-platypus"}`
(`text` atende Slack incoming webhooks, `content` atende Discord webhooks;
endpoints custom leem o campo que precisarem). Sucesso = qualquer 2xx por
destino; falha em ≥1 destino = exit 1. Só `http(s)` é aceito — outro esquema é
ignorado com aviso LOUD (conta como falha). A URL completa nunca é impressa
nos logs (tokens vivem no path) — só índice + host do destino.

Nada é hardcoded: sem destinos configurados o wrapper nem tenta rede.
`bin/kp-recon-export` só notifica com `KP_NOTIFY_WEBHOOK=1` explícito — e falha
de notificação nunca falha o export (aviso em stderr, exit preservado).

```bash
KP_WEBHOOK_URLS="https://hooks.slack.com/services/T.../B.../...,https://discord.com/api/webhooks/..." \
  kp-notify-webhook --stage 4 "correlação concluída, 3 CVEs"
KP_NOTIFY_WEBHOOK=1 kp-recon-export --target <nome> --file /tmp/recon-report.md
```

## 8. Instrumentação OTel do pipeline (opt-in, issue #57)

`bin/kp-otel` envolve qualquer comando do pipeline sem tocar no `zero`/Ollama —
mesmo padrão não-invasivo do `strix-otel`: gera `scan.id` por execução
(`cat /proc/sys/kernel/random/uuid`, ou `KP_SCAN_ID` externo para correlacionar
runs) e exporta um span de run OTLP/HTTP+JSON (`POST {endpoint}/v1/traces`).

| Env var                                   | Papel                                                                                                   | Default                       |
| ---                                       | ---                                                                                                     | ---                           |
| `OTEL_EXPORTER_OTLP_ENDPOINT`             | base OTLP `http(s)` (**obrigatório**, padrão OTel)                                                      | — (sem ele: exit 3, sem rede) |
| `KP_OTEL_ENDPOINT`                        | alternativa quando o padrão OTel não está setado                                                        | —                             |
| `OTEL_EXPORTER_OTLP_HEADERS`              | headers do export, `k=v,k=v` (padrão OTel; ex. `Authorization` p/ coletor HTTPS — valores nunca em log) | —                             |
| `OTEL_EXPORTER_OTLP_CERTIFICATE`          | caminho de um PEM de CA para coletor HTTPS com CA privada (padrão OTel; rustls não lê `SSL_CERT_FILE`)  | —                             |
| `KP_SCAN_ID`                              | `scan.id` externo (correlação de runs aninhados)                                                        | uuid do kernel                |
| `KP_OTEL_ENVIRONMENT` / `KP_OTEL_SERVICE` | environment / service.name do span                                                                      | `kp-local` / `keen-platypus`  |
| `KP_OTEL_OPENLIT`                         | `=1` encadeia `openlit-instrument` no alvo (**só alvos Python** com cliente LLM suportado)              | `0`                           |
| `KP_OTEL_TIMEOUT`                         | timeout do export em segundos                                                                           | `10`                          |

O span carrega `scan.id`, basename do comando (nunca argv completo — evita
vazar prompt para o coletor), estágio, exit code e timestamps; exit ≠ 0 vira
status ERROR. O exit code do `kp-otel` é sempre o do comando envolvido — falha
de export nunca falha o run (aviso em stderr). No caminho `KP_OTEL_OPENLIT=1`,
o `scan.id` é injetado nos spans openlit via `OPENLIT_CUSTOM_SPAN_ATTRIBUTES`
(padrão confirmado contra o `strix-otel` real em peer session T14); sem
`openlit-instrument` no PATH, falha LOUD (exit 3).

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 kp-otel --stage 4 -- kp-recon-export --target <nome> --file /tmp/recon-report.md
```

**Export é OTLP genérico (protocolo, não backend):** o `kp-otel` não conhece
Jaeger, Tempo, Loki ou Prometheus — ele só fala OTLP/HTTP com o endpoint
configurado. Aponte para o seu próprio coletor OTLP via env var (ex. genérico
atrás de HTTPS com auth):

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=https://otel-collector.example.com \
OTEL_EXPORTER_OTLP_HEADERS="Authorization=Bearer <token>" \
  kp-otel --stage 4 -- kp-recon-export --target <nome> --file /tmp/recon-report.md
```

Um único endpoint alimenta traces e — se o coletor do outro lado fizer
fan-out — métricas/logs nos backends dele, sem código por-backend no `kp-otel`.
Sem exportador Jaeger separado: redundante com o pipeline OTLP genérico acima.

## 9. Diagnóstico próprio + liveness pré-scan (issue #59)

`bin/kp-health` cobre os dois health-checks que faltavam no `bin/` (só havia
scripts de scan, nenhum diagnóstico) — o diagnóstico em si é FPC; `bin/kp-health`
é um dispatcher Python (issue #138). Probes de substrato continuam read-only
salvo `--install-missing` (confirmação TTY s/N, ou `--yes` / `KP_INSTALL_CONFIRM=1`;
nunca instala em CI/não-TTY sem isso). Prefere `~/.local` / `winget --scope user` /
Homebrew; apt/dnf/pacman só como fallback privilegiado. Ver `fpc/common/kpinstall.pas`.

| Escopo                           | O que checa                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| ---                              | ---                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| Substrato (default)              | `zero` presente + `--version`; `ollama list` de pé + nº de modelos; cada `bin/*` executável no repo (+ info se está no PATH); timestamp do último scan ok (`last-scan-ok` em `~/.local/share/kp-health`, via `--mark-scan-ok`)                                                                                                                                                                                                                                                                                                                                                             |
| Alvo (`--target`)                | DNS + TCP connect rápido (padrão 80+443, ou `--port N`) + HEAD HTTP(S) com `--http`/`--https` — gate barato pré-scan                                                                                                                                                                                                                                                                                                                                                                                                                                                                       |
| Instalação (`--install-missing`) | Se `zero`/`ollama` ausentes: user-local primeiro (`~/.local/bin`, `npm --prefix ~/.local`, `winget --scope user`, brew). Fallback privilegiado: apt/dnf/pacman / script oficial. TTY pergunta s/N; CI/não-TTY falha sem `--yes`. Sem caminho: falha e aponta este arquivo. `kp-harness-setup --install-deps` instala o harness e as skills do repo. `grype` entra quando falta (só pacote brew; apt não tem). `lynis`, `openscap-scanner`/`openscap` e o conteúdo SCAP (`ssg-base` ou `scap-security-guide`) só entram com `KP_HOST_POSTURE=1`. Sem script baixado para essas ferramentas. |

Não duplica o `kp-recon`: verificado que ele faz `nmap -sV --open` (o scan
pesado em si, sem gate barato antes) e o `kp-vuln-scan` dispara whatweb/curl/
nikto direto — nenhum probe leve existia. Alvo restrito a `[A-Za-z0-9._-]`
(também neutraliza injeção no probe TCP). Exit 0 = tudo ok (`info` não falha),
1 = algum fail, 2 = uso inválido. `--json` para consumo por máquina.

```bash
kp-health                                        # substrato
kp-health --target <host> --port 443 --https     # gate pré-scan
kp-health --mark-scan-ok                         # após um scan bem-sucedido
kp-health --install-missing --dry-run            # mostra o caminho escolhido, não instala
kp-health --install-missing                      # no TTY: pergunta s/N
kp-health --install-missing --yes                # opt-in explícito (também em CI)
kp-harness-setup --install-deps --yes            # zero (se preciso) + skills do repo
```

## 10. Publicação multi-audiência via pandoc (issue #4, fatia 1: templates)

`bin/kp-publish` pega o envelope data-boar-sdk `security_finding` (sdk#44 —
fonte comum, nenhum formato novo inventado) e gera 3 variantes: dev (técnico,
file:line ou host:porta, evidência, link NVD quando `rule_id` é CVE, veredito),
PMO (resumo executivo + tabela por severidade + texto-fonte citado, sem prosa
inventada) e CISO (registro de risco GRC com linhagem do envelope). Compila
MD→PDF/DOCX via pandoc direto (mesmo padrão determinístico do Carrion Crow:
números/estrutura sem IA, só a prosa sob contrato vinda dos campos `message`/
`evidence`). Severidade = mapeamento determinístico do SARIF `level`
(error→Alta, warning→Média, note→Baixa, none→Informativa) — não é cálculo CVSS;
CVSS v3.1/FIRST entra a montante via `kp-cve-lookup`/NVD (inspiração Pentest
Swarm AI, validada pelo operador na #4). Envelope fora do contrato = exit 3
sem renderizar; pandoc ausente/falha = exit 1 LOUD (publicar é o trabalho).
Comentário automático em PR/issue via `gh` é a fatia 2: `--comment-to
pr|issue:OWNER/REPO#NUM` posta resumo condensado (contagens + tabela + paths
dos MDs, nunca os relatórios completos) — SÓ com a flag explícita, nunca
automático. `--dry-run` imprime o corpo sem postar. `gh` ausente/sem-auth ou
falha no post = exit 1 LOUD com artefatos preservados.

**Linguagem: bash + python3 embutido** (`kp-publish` ainda; `kp-health` é FPC + dispatcher Python).

```bash
kp-publish --findings envelope.json --name lab-127 --out-dir ./publish-out
kp-publish --findings envelope.json --audience ciso --format pdf
kp-publish --findings envelope.json --name lab-127 --format jsonl --out-dir ./publish-out
kp-publish --findings envelope.json --name lab-127 --comment-to pr:DataBoar/keen-platypus#71 --dry-run  # preview sem postar
```

`--format jsonl` exporta achados brutos em JSON-lines (um objeto por linha), independente de
`--audience`, para ingestão em SIEM que faz tail de arquivo (Wazuh via Logcollector com decoder
JSON, Elastic Filebeat, Splunk forwarder, etc.). O KP só gera o `.jsonl`; a configuração no SIEM
fica do lado do operador. Exemplo Wazuh (referência externa — não gerenciado pelo KP):

```xml
<!-- ossec.conf (cliente) -->
<localfile>
  <log_format>json</log_format>
  <location>/var/log/kp/findings.jsonl</location>
</localfile>
```

Decoder JSON built-in do Wazuh lê um objeto por linha; campos achatados (`finding_id`,
`rule_id`, `level`, `severity_label`, `message`, `target`, `tool`, `pipeline_stage`, `bestial`,
`evidence`, `observed_at`, `exported_at`) vêm direto do envelope `security_finding` — sem
tradução SARIF→Wazuh proprietária.

## 11. Teste opt-in de credencial única (`kp-cred-check`, issue #73 Nível 2)

`bin/kp-cred-check` envia **exatamente uma** requisição HTTP POST com **um** par
user/password literal informado na CLI — nunca wordlist, nunca varredura, **nunca**
parte do `kp-vuln-scan` nem do pipeline default em `skills/security-recon/SKILL.md`.

Dupla autorização antes de rede: validação mecânica (alvo único + literais sem
vírgula/lista/arquivo) **e** confirmação explícita do executor
(`--confirmo-teste-unico` ou `KP_CRED_CHECK_CONFIRM=1`). Sem confirmação: preview
em stderr, **nenhuma** requisição, exit 1.

| Flag / env                          | Papel                                         | Default                 |
| ---                                 | ---                                           | ---                     |
| `--target`                          | host/IP único (mesma validação do `kp-recon`) | obrigatório             |
| `--path`                            | caminho absoluto do login (ex. `/login`)      | obrigatório             |
| `--user` / `--password`             | valores literais únicos na CLI                | obrigatórios            |
| `--user-field` / `--password-field` | nomes dos campos POST                         | `username` / `password` |
| `--allow-http`                      | usa `http://` (lab); sem flag exige HTTPS     | HTTPS                   |
| `--confirmo-teste-unico`            | confirmação do executor                       | ausente = preview only  |
| `KP_CRED_CHECK_CONFIRM=1`           | alternativa à flag de confirmação             | —                       |
| `KP_CRED_CHECK_TIMEOUT`             | timeout da única tentativa (s)                | `30`                    |
| `KP_CRED_CHECK_AUDIT_FILE`          | append da linha `AUDIT:` redigida             | —                       |

Comportamento de rede: **uma** tentativa `curl` POST, **sem** `-L` (sem follow de
redirect). Exit **4** quando a resposta indica rate-limit/lockout (HTTP 429 ou
corpo heurístico) — distinto de exit 0 com resultado interpretado. Saída passa
por `kp-redact`; linha `AUDIT:` registra `password_digest=` (sha256 truncado),
nunca a senha em claro.

```bash
kp-cred-check --target lab.example.com --path /login \
  --user operator --password '***' --confirmo-teste-unico --allow-http
```

**Não** encadeie no export (`kp-recon-export` / `kp-publish`) sem pedido explícito
do operador — estágio separado, opt-in, documentado na skill.

## 12. Verificação TLS via tshark (opt-in, issue #77 Nível 1)

Por padrão, `kp-vuln-scan` **não** captura pacotes. Só com opt-in explícito:

```bash
kp-vuln-scan <alvo> --tshark-tls-verify [--nmap-output <arquivo>]
# ou: KP_VULN_SCAN_TSHARK=1 kp-vuln-scan <alvo>
```

- BPF estreito (`host <alvo> and tcp port <porta>`) — só tráfego que o próprio scan abre.
- Exige `tshark` + permissão de captura (`CAP_NET_RAW` / grupo `wireshark` no Linux).
- O mesmo pré-requisito de host vale para `kp-passive-recon` (Nível 2, issue #167): grupo

  `wireshark` ou `setcap` no **dumpcap**. Detalhe em [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)
  · [docs/TROUBLESHOOTING.pt_BR.md](docs/TROUBLESHOOTING.pt_BR.md).

- Compara cipher/CN do handshake com `testssl.sh`/`sslyze`/openssl; pcap temporário é apagado.
- `KP_VULN_SCAN_TSHARK_CAPTURE_SEC` (default 10) limita duração da captura por porta.
- Nunca ativar em run-all, Stage 2 default ou por auto-detect de `tshark` instalado — ver

  `skills/security-recon/SKILL.md` Stage 2c.
