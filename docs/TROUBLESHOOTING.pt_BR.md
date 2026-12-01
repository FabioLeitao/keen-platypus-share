# Solução de problemas — Keen Platypus

**English:** [TROUBLESHOOTING.md](TROUBLESHOOTING.md)

Dicas curtas por **sintoma**. Cookbooks de instalação mais profundos: [`SETUP.md`](../SETUP.md) (*par pendente*).
Referência de comandos: [USAGE.md](USAGE.md) · [USAGE.pt_BR.md](USAGE.pt_BR.md). Instalação do KP:
[deploy/DEPLOY.md](deploy/DEPLOY.md).

---

## Dicas rápidas

| Sintoma                                                | Verifique primeiro                                                                                                                                                |
| -------                                                | ------------------                                                                                                                                                |
| Shim: binário nativo não encontrado                    | `./scripts/build-native-bins.sh` (ou `go build .` no crate). Mesma classe de lacuna que o `go-rewrite` do CI antes de compilar os binários Go.                    |
| `kp-passive-recon` / permissão do dumpcap              | Grupo **wireshark** no host ou `setcap` no **dumpcap** (não no sandbox do zero). Veja a seção abaixo.                                                             |
| `kp-recon` imprime `REJEITADO`                         | O alvo não é um único host (CIDR, lista, curinga, vazio).                                                                                                         |
| `[!] nmap: timeout`                                    | Aumente `KP_RECON_NMAP_TIMEOUT` (inventários completos em localhost costumam precisar de ~280s). O timeout é reportado; não prova sozinho que o wrapper quebrou.  |
| `[!] rdap:`                                            | Consulta RDAP pública falhou (rede/HTTP). O estágio 1 ainda roda o nmap. Loopback/RFC1918 pulam RDAP de propósito. `KP_RECON_RDAP=0` desativa.                    |
| `[!] nmap não instalado` / `[!] timeout não instalado` | Instale nmap e GNU `timeout`. Windows nativo pode não ter `timeout`; use ambiente tipo Unix para o Estágio 1.                                                     |
| Estágio 2 pula whatweb/nikto                           | Ferramenta ausente — skip esperado, não um host “limpo” silencioso.                                                                                               |
| NVD vazio / erros HTTP                                 | Rate limit sem `NVD_API_KEY` (5 req/30s); o stderr avisa quando a chave falta. HTTP 429 após as tentativas é exit **3** e `lookup_status` `failed` ou `partial`, não uma lista vazia limpa. Exit **0** com `lookup_status` `ok` e lista vazia é zero real. `--keyword` é ruído sem filtro de versão. |
| Camada A / `kp-stage45` exit 4                         | stdout do harness vazio (checagem de forma). Confirme skill carregada; veja seção de harness.                                                                     |
| `kp-layer-a` exit 5                                    | O substrato de inferência recusou a rodada (endpoint morto ou slots cheios). `kp-health --json`, bloco `inference`. Veja a seção do modelo local.                 |
| `kp-health` skill desatualizada                        | Rode `kp-harness-setup` após editar `SKILL.md`.                                                                                                                   |
| Instalação no CI trava ou fica muda                    | Sem TTY **não** deve instalar. Passe `--yes` / `KP_INSTALL_CONFIRM=1` ou pule.                                                                                    |
| `kp-notify-webhook` / Signal exit 3                    | Falta `KP_WEBHOOK_URLS` ou env do Signal — falha barulhenta por desenho.                                                                                          |
| TUI não resolve `bin/`                                 | Defina `KP_BIN` com o caminho **absoluto** do `bin/` do repositório (ex.: `/caminho/para/keen-platypus/bin`), ou execute `kp-tui` num checkout em que `tui/kp-tui` fica ao lado de `../bin` com shims instalados. Sem fallback para `~/Projects/...` nem `bin/` do cwd. |
| TUI “perdeu” o resto do nmap                           | O painel **trunca** saída longa; o texto completo ainda foi produzido pelo wrapper. Inicie com `./tui/kp-tui` (ou pipx `kp-tui`) — não existe `bin/kp-tui`.       |
| Revisão faseada / tier externo parece travada para sempre | Prompts acima de ~64 KiB passam por `kp-redact`; builds antigos podiam travar no stdin antes de ler stdout. Atualize o FPC `kpcommon` (`RunCaptureEx` / `RunCaptureStreamsEx`) e recompile os nativos. |
| Ollama / `zero` “muito lento”                          | `uptime`, `free -h`, `ollama ps`; feche sessões tmux `zero-review` sobrando. Veja seção de modelo local.                                                          |
| Ordem de listagem FPC vs bash                          | Iteração de diretório deve ser **ordenada** (veja abaixo).                                                                                                        |
| `KP_HARNESS_TRANSPORT` inválido                        | Deve ser exatamente `acp` ou `exec`; qualquer outro valor falha antes do harness rodar (ferramentas em fases e Camada A).                                         |
| Perfil externo recusado                                | Adicione `--allow-external-tier` ou `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1`; só API key não é consentimento.                                                          |
| Sage configurado mas mudo/embutido                     | Arquivo ausente, timeout ou Sage exit ≠ 0 → fallback **embutido** (esperado). Ferret/Lynx não estão ligados.                                                      |
| Bats `git clone` exit 128 / `No space left on device` no `check-all --fast` | tmpfs de `/tmp` cheio (clones bats + sobras). `scripts/run-kp-tests.sh` roda a suíte com `TMPDIR` num diretório só dela em `$HOME/.cache/bats-tmp` (ou no `BATS_TMPDIR` de quem chama) e o remove; libere `/tmp` se precisar (`df -h /tmp`, remova `kp-*` antigos). Veja seção abaixo. |

---

## Bats herméticos e `/tmp` (tmpfs)

Vários `.bats` (`kp_lint_only.bats`, `kp_clone_test_repo` no helper) fazem `git clone` do checkout
inteiro em `${BATS_TEST_TMPDIR}`. O Bats deriva seus temporários de `${TMPDIR:-/tmp}`; em muitos Linux `/tmp` é **tmpfs** (ex.: 16 GiB
= metade da RAM). Um `./scripts/check-all.sh --fast` completo pode encher o tmpfs; o próximo clone
falha com **git exit 128** e `No space left on device`. O nome do teste pode citar **gofmt**/lint
mesmo quando a causa real é **disco**, não formatação.

**Padrão (runner do repo, keen-platypus#463):** o bats 1.11 ignora o `BATS_TMPDIR` do ambiente e
o define como `${TMPDIR:-/tmp}`; por isso o antigo `export BATS_TMPDIR=…` do
`scripts/run-kp-tests.sh` nunca valeu, e a suíte sempre escreveu no `/tmp`. Agora o script roda o
bats com `TMPDIR`, `TMP` e `TEMP` apontando para um diretório novo da execução, criado em
`$HOME/.cache/bats-tmp` (disco), ou no `BATS_TMPDIR` de quem chama (o `scripts/ci-parity.sh` define).
Os binários testados veem o mesmo `TMPDIR`: essa é a mudança no ambiente deles, e é o objetivo —
o que um teste ou um binário deixar ali, com **qualquer nome**, faz a execução falhar com a lista
(`kp_run_tmp_hygiene`, `scripts/lib/kp-tmp-hygiene.sh`), e o diretório é sempre removido. O único
nome tolerado é `kp-health-state` (caminho fixo que o `test_helper.bash` recria em todo teste),
declarado só nessa lib. Teste que precisa de espaço temporário usa `BATS_TEST_TMPDIR` (ou
`BATS_FILE_TMPDIR` no `setup_file`), que o bats remove sozinho. Pre-push e `check-all` usam esse
script — em geral não precisa exportar nada.

**Manual / um arquivo só:**

```bash
mkdir -p "$HOME/.cache/bats-tmp"
TMPDIR="$HOME/.cache/bats-tmp" bats tests/bats/kp_lint_only.bats
```

**Se `/tmp` ainda estiver cheio:** `df -h /tmp` e remova árvores suas e obsoletas (ex.:
`/tmp/kp-main-check`, `/tmp/kp-lint-only-*`, `/tmp/kp-striker-*`).

**Backlog (não implementado):** helper com `git worktree` no `test_helper.bash` para evitar clone
completo em cada teste de lint — em `docs/plans/PLANS_TODO.md` (backlog lab).

---

## Transcrição do estágio 1 e podman rootless

`kp-recon` imprime o nmap no stdout e não grava o arquivo de `--nmap-output`. Salve com `tee` (ou um redirect) e passe esse arquivo a `kp-vuln-scan` e `kp-template-scan`. Um pipe (`kp-recon ALVO | kp-vuln-scan ALVO`) também serve. Sem os dois, o stderr avisa e o scan usa as dez portas web padrão.

O IP de um container podman rootless não é roteável a partir do host. Rode o mesmo comando de alvo único dentro de `podman unshare --rootless-netns`. Isso não libera um segundo alvo, CIDR ou lista.

## Shim Python vs nativo ausente

Depois do #138, `bin/kp-recon` é um despachante Python. Se `go/kp-recon/kp-recon` (ou o payload pipx)
estiver ausente, o processo **não** volta para bash e **não** imprime
`REJEITADO` por alvo inválido. Você recebe erro de binário ausente.

Correção: compile o nativo e tente de novo. `KP_NATIVE_BIN` aponta para um arquivo explícito.

---

## kp-passive-recon (privilégio de captura tshark)

`kp-passive-recon` é um wrapper **direto** de `tshark` (issue #167 / #77 Nível 2). **Não**
roda dentro do `zero`. O sandbox do harness não tem `CAP_NET_RAW`; capacidade de captura é fato do **host**.

No Linux você precisa de `tshark` no `PATH` **e** um dos seguintes:

1. Seu usuário no grupo **`wireshark`** (Debian/Ubuntu: `sudo usermod -aG wireshark "$USER"`, depois

   novo login), **ou**

1. Capabilities no **dumpcap** (helper que o tshark usa), por exemplo:

   `sudo setcap cap_net_raw,cap_net_admin=eip "$(command -v dumpcap)"`

Então `dumpcap -D` / `tshark -D` devem listar interfaces sem root. `kp-passive-recon` usa
`tshark -T fields` (nunca `-T json`: JSON do tshark repete `ip.addr` em loopback e parsers ingênuos
rejeitam a chave duplicada). Captura opcional de pacotes é o `[count]` posicional. Captura vazia é
**falha barulhenta** (`0 packets captured`), não skip silencioso. Sobrescreva binário/timeout:
`KP_TSHARK_BIN`, `KP_PASSIVE_RECON_TIMEOUT_MS` (padrão 60000).

Relacionado: SETUP.md §12 (`kp-vuln-scan --tshark-tls-verify`) usa o mesmo privilégio de host; esse
caminho **pula** verificação TLS quando a captura é negada. `kp-passive-recon` **não** pula.

---

## Temporização do nmap

`kp-recon` envolve o nmap com `timeout ${KP_RECON_NMAP_TIMEOUT:-60}s`. Inventários ocupados em localhost
precisam de orçamento maior (`QUICKSTART.md` usou **280**). O wrapper ainda redige via
`kp-redact`. Uma linha de timeout no stdout é **evidência do limite disparando**, não prova de host
vazio — leia o que o nmap emitiu antes do kill.

---

## API NVD

`bin/kp-cve-lookup` fala com `services.nvd.nist.gov`. 403/429/5xx transitórios: espere e tente de novo
(regra de agente: até três tentativas, depois marque não verificado). `NVD_API_KEY` opcional aumenta o
orçamento. Produto+versão (`--product` / `--version` ou `--batch`) é o caminho suportado; busca por
keyword é fallback e **não** escopa versão.

Nunca invente CVE se a API não retornar nenhum.

## CISA KEV

O `kp-cve-lookup` não baixa o catálogo da CISA. A participação vem de `cisaExploitAdd` no registro
NVD já obtido e, em seguida, do snapshot pinado
`data/kev/known_exploited_vulnerabilities.json` (catalogVersion **2026.10.02**, publicado em
**2026-10-02**, sha256 em `data/kev/PIN`). Use `KP_KEV_SNAPSHOT` só para trocar esse arquivo.
Snapshot ausente ou corrompido deixa `in_kev` em `unknown`. `false` exige o snapshot verificado e
a CVE ausente nele. Fora do KEV não é não explorado.

---

## Modelo local e timeouts do harness

Antes de declarar Ollama ou `zero` quebrados:

1. `uptime` e `free -h` — builds sobrando ou sessões `zero-review` inflam a carga (queda documentada

   de load average ~10 para ~1,5 após fechar sessões penduradas).

1. `kp-health --json` e leia `inference` (`backend`, `model`, `num_ctx_loaded`,

   `reachable`, `notes`). ik_llama / llama-server em porta OpenAI-compat local:
   defina `KP_OPENAI_BASE_URL` (ou aponte `KP_OLLAMA_URL` nessa base); espere
   `backend: openai-compat` mesmo quando `ollama list` falhar — essa linha de CLI é
   **informativa**, não “substrato caído” falso. `reachable: null` significa que a URL não estava
   em loopback/privada (sem egress oculto; #261). `ollama ps` traz os mesmos fatos quando você
   quer a CLI Ollama. O exit **5** de `kp-layer-a` é essa recusa: o endpoint está
   morto, ou `slots_busy` é pelo menos `slots_total` (stderr `inference slots full`).
   Leia `reachable`, `slots_busy`, `slots_total` e `num_ctx_loaded` no objeto
   `inference`, libere um slot ou aponte o backend para um endpoint local
   alcançável e rode de novo. `num_ctx_loaded: null` é só aviso em stderr; o
   harness ainda roda e o processo sai 0.

1. Quirks de modelo. O KP não tem mais cliente HTTP de modelo: toda chamada passa pelo harness, onde o

   controle de raciocínio é o campo `effort` de uma linha da matriz. `lfm2.5:latest` é modelo
   thinking: ignora `think:false` e `reasoning_effort:"none"` em `/v1` e em `/api/chat` nativo, e
   vaza `<think>` cru em `content`.
   `qwen3.5:9b` respeita `reasoning_effort` `none` em `/v1` (veja a thread
   [#212](https://github.com/FabioLeitao/keen-platypus-share/issues/212)).

1. `ZERO_RESPONSE_HEADER_TIMEOUT=300s` (ou equivalente) pode esperar a janela inteira e ainda **não**

   obter conclusão em CPU limitada — pode ser hardware, não bug do KP
   ([OPERATOR_PLAYBOOK.md](OPERATOR_PLAYBOOK.md)).

A Camada A deve passar por `KP_HARNESS_CMD`, não por cliente HTTP Ollama montado na mão
(`kp-validate-phased` já passa pelo harness, mas ainda é spike, não Estágio 4.5).

### Permissões do diretório de modelos Ollama (instalação Linux via pacote)

*Contexto: keen-platypus#247 — backends locais alternativos (por exemplo ik_llama.cpp com API
compatível com OpenAI) podem precisar **ler** blobs GGUF no layout do Ollama do sistema.*

Em algumas instalações Linux os três níveis abaixo ficam `700` `ollama:ollama`. Mesmo usuários no
grupo `ollama` não conseguem percorrer ou ler a árvore; outro servidor apontando para os mesmos
arquivos recebe “permission denied”.

Caminhos típicos (ajuste se o pacote usar outro layout):

- `/usr/share/ollama`
- `/usr/share/ollama/.ollama`
- `/usr/share/ollama/.ollama/models`

**Correção (operador, exige sudo):** `chmod 750` nos três níveis:

```bash
sudo chmod 750 /usr/share/ollama
sudo chmod 750 /usr/share/ollama/.ollama
sudo chmod 750 /usr/share/ollama/.ollama/models
```

**Compromisso de segurança:** qualquer usuário no grupo `ollama` pode ler os blobs de modelo no
disco (pesos normalmente não são segredo em lab, mas é mais permissivo que `700` só do dono). Não
exponha a porta HTTP do Ollama à rede sem decisão separada.

**Verificação:**

```bash
groups    # deve incluir ollama se você depende da leitura via grupo
namei -l /usr/share/ollama/.ollama/models
test -r /usr/share/ollama/.ollama/models && echo "legível"
```

Checagens futuras no `kp-health` podem validar esse layout (#247); hoje só verificação manual.

Sandbox: `zero` 0.8.0 com `network=deny` **bloqueia** recon salvo chamada que conceda rede.
`gh` dentro do sandbox pode ser negado em `~/.config/gh/hosts.yml`. Isso é política do harness, não
CVE ausente.

---

## Overflow do painel TUI

O TUI mantém painel de evidência de **altura fixa**. `truncateForPanel` corta linhas extras e informa o
total **real**. Não reescreve linhas mantidas. Scroll não é pager completo: use a CLI e
`tee` se precisar do dump completo de nmap/nikto.

Tecla de julgamento é **`j`** (não `down` — `j` também move para baixo no seletor de missão).
Depois que o alvo está definido, `j` julga; `down`/`k` movem a lista de achados.

Estágio 5: só **`S`** inicia `kp-deep-test`. Setas nunca disparam isso.

---

## Ordem de diretório FPC (`FindFirst`)

FPC `FindFirst`/`FindNext` **não** ordena. O `kp-health` inicial listava `bin/*` na ordem bruta do
filesystem, diferente do bash `for tool in "$BINDIR"/*`. Isso quebrou testes de paridade. `ProbeBins`
agora ordena via `TStringList.Sorted` (`fpc/common/kphealth.pas`).

Qualquer port FPC futuro que itere diretório deve **ordenar explicitamente** para coincidir com glob bash.

---

## FPC e HTTPS estático

Não tente linkar HTTPS estaticamente no FPC para notify. `opensslsockets` + `-Xt` falha
(`undefined reference to '_DYNAMIC'`). Use `kp-notify-webhook` (Rust/rustls). Locais FPC ficam
linkados dinamicamente — [TECH_GUIDE.md](TECH_GUIDE.md) §7.

---

## Instalação de dependências (`kpinstall`)

| Situação                        | O que você deve ver                                           |
| --------                        | -------------------                                           |
| TTY interativo                  | `[s/N]` antes de winget/brew/apt/…                            |
| CI / stdin pipeado              | Falha + instrução salvo `--yes` / `KP_INSTALL_CONFIRM=1`      |
| Sem caminho de pacote conhecido | Falha + `SETUP.md` (não skip silencioso)                      |
| Usuário vs root                 | Prefixo local do usuário primeiro; sudo/doas só como fallback |

Se um gerenciador falta ou elevação é negada, isso é classe de falha nova esperada após
#138 — corrija gerenciador/sessão e rode de novo com `--yes` explícito em automação.

---

## Maturidade por plataforma

| SO                    | O que “funciona” significa hoje                                                       |
| --                    | --------------------------------                                                      |
| Linux, macOS, Windows | Smoke **host-run** no CI para nativos; Linux também tem suite bats hermética          |
| FreeBSD, Solaris      | Só evidência de cross-compile + `file(1)` — **não** trate como certificado em runtime |

Se algo falha só em FreeBSD/Solaris, trate como runtime não verificado até existir execução no host —
não como “upstream compilou, então KP está ok” silencioso.

---

## Sage / Ferret / Latent Lynx

**Sage** (`bin/kp-sage-triage`): se `KP_SAGE_ENDPOINT` e `KP_SAGE_LICENSE_JWT_FILE` estão ambos
definidos e o caminho da licença existe, o KP roda o pre-flight `kp-license-check` (âncora híbrida
embutida e grant `keen-platypus`) e tenta `KP_SAGE_BIN` (padrão `sage`) com
`KP_SAGE_TIMEOUT` (padrão 10s, fixado em 2026-10-06: cinco execuções frias depois que o
sage-remora `83a21a8` liberou o pool de agents, máximo 2,576 s, o dobro desse máximo
arredondado para o próximo múltiplo de 10). Só o caminho JWT é ponteado (`SAGE_LICENSE_JWT_FILE`, quando o
caller deixou vazio). O KP nunca define chave pública; Sage Remora verifica com âncora embutida
própria (sage-remora#74). Falha, timeout ou stdout vazio → JSON com
`triage_source=embedded` e rótulo de Sage indisponível — **não** erro duro, **não**
bloqueio de `S` no TUI. Env não definido → embutido imediato; o binário Sage não inicia.

**Ferret** e **Latent Lynx** têm só decisões de arquitetura. Variáveis de ambiente extras desses
produtos são ignoradas pelo KP hoje. Veja [USAGE.md](USAGE.md) §7.

`bin/kp-deep-test` fala só com `strix` local.

---

## Ainda travado

1. Reproduza com o wrapper **exato** (nunca linha nmap montada na mão).
1. Capture código de saída e stdout/stderr.
1. Para sessões de agente: três tentativas, depois **não verificado** — [AGENTS.md](../AGENTS.md).
