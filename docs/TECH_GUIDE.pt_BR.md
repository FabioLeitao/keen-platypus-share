# Guia técnico (Keen Platypus)

**English:** [TECH_GUIDE.md](TECH_GUIDE.md)

Requisitos, instalação do **próprio KP**, configuração do harness e onde o código fica. Passo a passo
de comandos para o operador: [USAGE.md](USAGE.md) · [USAGE.pt_BR.md](USAGE.pt_BR.md). Sintoma → checagem:
[TROUBLESHOOTING.md](TROUBLESHOOTING.md). Instalar/executar a ferramenta (não o alvo do scan):
[deploy/DEPLOY.md](deploy/DEPLOY.md).

Notas de toolchain humana para **zero**, Ollama, nmap, Signal, … continuam em [`SETUP.md`](../SETUP.md)
(*par pendente*). Este arquivo não duplica esse cookbook.

---

## 1. O que o KP é (e o que não é)

- **É:** um CLI poliglota + TUI opcional. Estágios determinísticos são Go / FPC / Rust;

  Python só **despacha** nativos ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)).

- **Não é:** uma API REST, stack Docker Compose, workload Kubernetes ou banco sink de findings

  (capítulos de deploy do Data Boar não se aplicam).

Arquitetura: [ADR-0004](adr/ADR-0004-mission-domain-and-substrate.md),
[ADR-0005](adr/ADR-0005-mechanical-vs-judgment-pipeline.md),
[ADR-0006](adr/ADR-0006-validation-agent-stage-4-5.md).

---

## 2. Requisitos

### 2.1 Sempre necessários para *executar* uma missão de recon

| Dependência                                            | Motivo                                                                  |
| -----------                                            | ------                                                                  |
| Python **≥ 3.9** + **pipx**                            | Entrada fina (`pywrap/`)                                                |
| Nativos compilados para as ferramentas que você invoca | Saídas Go/FPC/Rust que o shim localiza                                  |
| `nmap`                                                 | Estágio 1 (`kp-recon`)                                                  |
| GNU `timeout`                                          | Estágio 1 limita o nmap (Linux/macOS; Windows: veja nota de plataforma) |
| `bin/kp-redact` (Go; shim Python)                      | Filtro fail-closed na captura mecânica                                  |
| Autorização de rede para **um** host                   | Regra de produto, não de pacote                                         |

O estágio 2 (`kp-vuln-scan`, Go) espera adicionalmente parte de: `whatweb`, `curl`, `nikto`, opcional
`testssl.sh` / `sslyze` / `tshark`. Ferramentas opcionais ausentes **avisam e pulam**.

Estágio 3 (`kp-cve-lookup`, Go): HTTPS para NVD CVE/CPE 2.0 (`encoding/json`, sem `jq`). Opcional
`NVD_API_KEY` como header `apiKey`. Publicação do estágio: `pandoc`, `gh` se for comentar.

Julgamento / Layer A: um **harness** (padrão `zero`) mais um LLM local ou BYO. O KP não
fixa `zero exec` em FPC/Go — veja §5.

### 2.2 Toolchains para *compilar* nativos (desenvolvedores / CI)

| Linguagem                  | Componentes                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| ---------                  | -----------                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                 |
| Go                         | `go/kp-recon` (nmap + RDAP HTTPS via stdlib), `go/kp-layer-c`, `go/kp-redact` (RE2), `go/kp-cred-check`, `go/kp-publish`, `go/kp-vuln-scan`, `go/kp-template-scan`, `go/kp-cve-lookup` (NVD HTTP+JSON, `CGO_ENABLED=0`), `go/kp-stage4` (junção de id de CVE em `kp-finding.v1`), `go/kp-license-check` (trust anchor embutido; override de chave só com `-tags licensetest`), `go/kpreceipt` / `kp-receipt-validate`, `go/kp-inventory`, `go/kp-baseline` (baseline/supressões no repo alvo), `go/kp-code-security` (execução pre-PR + relatórios), `go/kpreport`, `go/kppolicy`, `go/kpscan` (helpers compartilhados de alvo/TLS), `tui/` |
| FPC 3.2.x                  | `fpc/kp-health`, `kp-harness-setup`, `zero-review`, `kp-layer-a`, `kp-stage45`, `kp-passive-recon`, `kp-deep-test`, `kp-sage-triage`, `kp-lynx-query`, `kp-review`, `kp-review-phased` (também modos argv `kp-issue-triage`, `kp-validate-phased`), `kp-recon-export`, `kp-recon-export-audience`, `kp-code-review`, `kp-code-review-pr-comment`, `kp-validate`                                                                                                                                                                                                                                                                             |
| Rust                       | `rust/kp-notify-webhook`, `rust/kp-notify-signal`, `rust/kp-otel` (HTTPS: rustls; estático: alvo musl)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                      |
| Python                     | somente `pywrap/`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| Go (helper ACP do harness) | `go/kp-acp/` — sessão ACP em linhas JSON usada quando `KP_HARNESS_TRANSPORT=acp`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |

Em um comando a partir da raiz do repositório: `./scripts/build-native-bins.sh`. O script termina
gravando `bin/.kp-build-stamp`: **v1** = `commit` + `dirty`; **v2** acrescenta `binaries[]` com
`name`, `path` relativo, `sha256` e `sources` (Go → árvore `go/` inteira; FPC → `fpc/<dir>` +
`fpc/common`; Rust → `rust/<crate>`; `kp-tui` → `tui` + `go/`). `kp-health` e o dispatcher
`bin/kp-*` usam o v2 para defasagem por binário (`git diff` nos caminhos, sha256); carimbos v1
mantêm só o aviso grosso commit ≠ `HEAD`. O mesmo script embute esse commit: Go
`-ldflags -X`, FPC `kpbuildstamp.inc` com `-dKP_BUILD_STAMP`, Rust `KP_BUILD_COMMIT` /
`KP_BUILD_DIRTY`. Um `--version` sem operando imprime `kp-build <commit> dirty=<true|false>`.
Um build que não rodou o script imprime `kp-build unknown dirty=unknown`. O Rust só
carimba `KP_BUILD_COMMIT` quando o valor é hex minúsculo de 7 a 64 caracteres; qualquer
outro valor, inclusive uma quebra de linha, vira `unknown`. Silenciar stderr do
dispatcher: `KP_NO_STALE_WARN=1`. Correção: rodar o script de build de novo. O sidecar está no
gitignore; jobs de CI que só compilam Go não são afetados quando pulam o build nativo completo.
Wrapper do operador: `./scripts/build-operator-native.sh` (mesmo carimbo).

**Novo nativo Go `bin/kp-*`:** crie `go/<módulo>/` (+ `cmd/<nome>/` se precisar), inclua o módulo em
`scripts/build-native-bins.sh` e `scripts/cross-compile-kp.sh`, `scripts/lib/kp_sbom_cdx.py`,
`pywrap/src/keen_platypus/dispatch.py` e `pywrap/pyproject.toml`, shim `bin/kp-*`,
`scripts/lib/kp_cli_surface.py` (depois regenere man/completion) e liste
`go/<módulo>/<binário>[.exe]` em `.gitignore`.

O CI também faz cross-compile de alvos de evidência; veja
`docs/plans/PLAN_KP_RETIRE_BASH_CROSSPLATFORM.md` ([índice de planos](README.pt_BR.md#planos-e-pmo-somente-em-inglês)).

---

## 3. Instalar o KP

Caminho preferido do operador: [deploy/DEPLOY.md](deploy/DEPLOY.md) (`pipx install ./pywrap` depois que
os nativos existirem). Em checkout: `PYTHONPATH=pywrap/src` ou os shims Python commitados em `bin/`.

`kp-health --install-missing` e `kp-harness-setup --install-deps` podem instalar **deps de host
ausentes** (Ollama, zero, …) via **gerenciadores nativos**. A lógica é **FPC** (`fpc/common/kpinstall.pas`),
não Python. O harness é `KP_HARNESS_CMD` (padrão `zero`); só o `zero` tem instalador, então para
outro harness ausente os dois comandos o nomeiam e não instalam nada (keen-platypus#469).

| Regra                    | Comportamento                                                                                                                                                                                                  |                                                               |
| -----                    | -------------                                                                                                                                                                                                  |                                                               |
| Confirmação              | TTY: prompt `[s/N]`. Non-TTY / CI: **recusa** com instruções salvo `--yes` ou `KP_INSTALL_CONFIRM=1`. `--dry-run` só imprime.                                                                                  |                                                               |
| Privilégio               | **User-local primeiro** em todo OS (`~/.local/bin`, prefixo pipx/npm, `cargo --root`, `winget --scope user`, Homebrew de usuário). apt/dnf/pacman/choco privilegiados só se não houver caminho sem privilégio. |                                                               |
| Gerenciador desconhecido | Falha explícita + aponta para `SETUP.md`. Sem `curl \                                                                                                                                                          | sh`. Scripts são baixados para arquivo e executados com args. |

---

## 4. Layout da árvore

```text
pywrap/                 pacote pipx (somente dispatch)
bin/kp-*                shims Python (TUI: rodar tui/kp-tui após build — sem bin/kp-tui)
go/                     kp-recon, kp-layer-c, kp-redact, kp-cred-check, kp-publish, kp-vuln-scan, kp-template-scan, kp-cve-lookup, kp-stage4, kp-license-check, kpscan, kp-acp
tui/                    binário kp-tui (tui/kp-tui)
fpc/                    health, harness-setup, zero-review, layer-a, stage45, passive-recon, deep-test, sage-triage, lynx-query, review, review-phased, export, code-review, validate
rust/                   kp-notify-webhook, kp-notify-signal, kp-otel
skills/                 security-recon, code-review (inglês; carregadas pelo harness)
AGENTS.md               regras always-on para agentes (inglês)
scripts/*.sh            só desenvolvedor/CI — não é o caminho de execução do app
```

Payloads para uma wheel futura: `keen_platypus/payloads/<os>-<arch>/`.

---

## 5. Configuração agnóstica de harness

[AGENTS.md](../AGENTS.md): o KP detém missão e evidência; o **harness** detém sessão e modelo.
Review phased, Layer A, juízes da TUI e `kp-review` chamam o harness — de preferência via **ACP**
([ADR-0012](adr/ADR-0012-model-access-harness-acp.md) Accepted). Não há cliente HTTP suportado direto
para Ollama/OpenAI a partir do código de missão do KP (`tests/bats/kp_no_direct_llm_http.bats`).

| Variável                                                           | Padrão                  | Papel                                                                                                                                                                                                                                                                                                          |
| --------                                                           | ------                  | -----                                                                                                                                                                                                                                                                                                          |
| `KP_HARNESS_CMD`                                                   | `zero`                  | Binário do harness                                                                                                                                                                                                                                                                                             |
| `KP_HARNESS_EXEC_SUBCOMMAND`                                       | `exec`                  | Subcomando quando `KP_HARNESS_TRANSPORT=exec`                                                                                                                                                                                                                                                                  |
| `KP_HARNESS_TRANSPORT`                                             | `acp`                   | `acp` (sessão JSON-line via `go/kp-acp/`) ou `exec` (`zero exec …`) — valores inválidos falham fechado                                                                                                                                                                                                         |
| `KP_HARNESS_ACP_CMD`                                               | (vazio)                 | Se definido, argv completo do agente ACP (substitui o split abaixo)                                                                                                                                                                                                                                            |
| `KP_ZERO_ACP_BIN` / `KP_HARNESS_CMD` + `KP_HARNESS_ACP_SUBCOMMAND` | `zero` + `acp`          | Binário e subcomando do agente quando `KP_HARNESS_ACP_CMD` não está definido                                                                                                                                                                                                                                   |
| `KP_REVIEW_LADDER_PROFILES`                                        | (vazio)                 | Perfis de harness separados por vírgula para `--provider ladder`; vazio = só perfil ativo                                                                                                                                                                                                                      |
| `KP_REVIEW_LADDER_ALLOW_EXTERNAL`                                  | off                     | Precisa ser truthy (ou usar CLI `--allow-external-tier`) antes de perfis `baseUrl` externos rodarem                                                                                                                                                                                                            |
| `KP_LAYER_A_HARNESS_EXTRA_ARGS`                                    | (vazio)                 | argv extra opaco para Layer A, separado por espaço. Anexado a `Extra` depois de `-f`/`-m`, sem parse. O harness ativo interpreta os tokens.                                                                                                                                                                    |
| `ZERO_RESPONSE_HEADER_TIMEOUT`                                     | `900s` na escada phased | Espera do header exportada ao processo filho do harness em exec e ACP. Um valor já exportado pelo operador permanece. Provisório até uma distribuição medida; a faixa pretendida é 270–300s (keen-platypus#386). `kp-review` é a escada faseada; o caminho de um prompt só foi aposentado (keen-platypus#390). |
| `ZERO_STREAM_IDLE_TIMEOUT`                                         | `900s` na escada phased | Espera ociosa entre pedaços do stream, com a mesma regra de exportação do timeout de header.                                                                                                                                                                                                                   |

Montagem: `fpc/common/kpharnessinvoke.pas` e `fpc/common/kpharnessacp.pas` (Layer A /
`kp-stage45`, matriz phased). Trocar o harness no futuro não deve exigir editar todo script.

### Versão do `zero` e patches do fork

- **Mínimo suportado:** `0.13.0`, regra em `fpc/common/kpversion.pas` (compartilhada por kp-doctor
  e kp-health). Metadado de build depois de
  `+` não entra na precedência (`0.13.0+up.9...databoar...` satisfaz o mínimo); pré-release
  (`0.13.0-rc1`) é recusada.
- **Recomendado:** `>= 0.14.0` (decisão do operador em 27/nov/2026). Release de referência:
  `v0.14.0` de `Twigpine/zero`; artefato `zero-v0.14.0-linux-x64.tar.gz`, sha256
  `978ef4cd3aea807cb28f98067b6971e130f53b074caa83c9d8509c26684d9573`
  (conferido com `gh release view v0.14.0 --repo Twigpine/zero`). O KP nunca rebaixa uma versão
  superior já instalada.
- **Origem:** upstream público `Twigpine/zero`. Um build local pode estar à frente da release
  pública — em 27/nov/2026 o host de desenvolvimento rodava
  `0.14.0+up.0.8d23195f.databoar.bf0010f0.rmodel.sbxcompanion.acphard.ustats`. O sufixo identifica
  patches do fork, não uma versão publicada.

O upstream puro `v0.14.0` **não traz** os patches abaixo. O que se perde, lido do código do KP e
do gabarito do fork (`build/patch-labels.tsv` e `docs/upstream/*.md` em `FabioLeitao/zero`):

| Patch | O que faz | O que o KP perde sem ele | Estado no upstream em 27/nov/2026 |
| --- | --- | --- | --- |
| `rmodel` | Grava o `resolvedModel` informado pelo provedor no evento de uso (`internal/usage`, `internal/zeroruntime`). | `ReadSessionUsage` (`fpc/common/kpphasedusage.pas`) e o campo `model_source` do relatório (`fpc/common/kpphasedreport.pas`) deixam de registrar o modelo que respondeu: a origem cai para proxy/alias. Isso afeta a auditoria com modelo fixo e perfis `auto` (5.5). | [#1148](https://github.com/Twigpine/zero/issues/1148) aberta, sem PR. |
| `acphard` | Limites de tamanho de frame e de goroutines no ACP. | A escada phased usa ACP por padrão; sem o patch não há esse limite no cliente. | PR [#944](https://github.com/Twigpine/zero/pull/944) aberta, não mesclada (issue #923). |
| `sbxcompanion` | `make build` também compila `zero-linux-sandbox` no Linux e `make clean` o remove. | Nada para quem instala a release: `zero-linux-sandbox` vem no artefato público. Afeta só quem compila o zero a partir do código. | Sem PR; rascunho de Discussion no fork. |
| `ustats` | Resumo de atividade no fim de `zero usage report` (sessões, prompts, passos, resultados de tool, dias ativos, streak e heatmap). | Esse resumo não aparece: as ajudas das releases `v0.13.0` e `v0.14.0` terminam no estimador de custo. | Sem trilha no upstream; rótulo presente em `build/patch-labels.tsv` do fork. |

Já incorporados na release pública, portanto **não** são perda: sandbox degradado (#1082, na
v0.14.0), timeout de header (#1106), uso de tokens em ACP (#1137) e `workspaceindex` respeitando
`.gitignore`. O inventário `docs/upstream/inventario.md` do fork é o gabarito datado desses estados.

### Binários `kp-*` aninhados (`RunKpBin`)

Orquestradores FPC resolvem helpers na allowlist via `RunKpBin` em `fpc/common/kpcommon.pas`
(`ResolveKpBinPath`). Ordem: env de override por ferramenta (só caminho absoluto), depois
`KP_BIN`/`bin/`, depois o nativo do repositório (`go/kp-recon/kp-recon`,
`fpc/kp-code-review/kp_code_review`, …), depois `PATH`. Override relativo é rejeitado.
**`KP_RECON_BIN`** substitui `kp-recon` em `kp-validate` e em `kp-validate-phased` com alvo
completo (não no modo `--finding` de uma linha, que não chama recon). Testes herméticos definem
`KP_RECON_BIN` para um stub; não dependem de um `kp-recon` falso no início do `PATH`.
**`KP_CODE_REVIEW_BIN`** substitui `kp-code-review` em `kp-review`, `kp-review-phased` e
`kp-issue-triage` (varredura determinística da Etapa 1). Sem override, usa o nativo em
`fpc/kp-code-review/kp_code_review` (não um shim homônimo no `PATH`). Testes herméticos
definem `KP_CODE_REVIEW_BIN` para um stub em `tests/fixtures/bin-stubs/`.

## Cenário — forçar transporte exec para um dry-run de Layer A:

```bash
KP_HARNESS_TRANSPORT=exec kp-layer-a --from-layer-c layer-c.json --dry-run
```

## Cenário — review phased de PR com ladder (precisa auth `gh`):

```bash
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder
# Tier cloud externo adicionalmente exige --allow-external-tier ou KP_REVIEW_LADDER_ALLOW_EXTERNAL=1
```

**Skills** na escada phased (`kp-review-phased`, `kp-issue-triage`, `kp-validate-phased`) são o
corpo de `skills/<name>/SKILL.md`, embutido depois da linha `/<skill>`. ACP e exec não expandem
esse comando. Nenhuma flag nem variável de ambiente desliga o embed. Uma linha da matriz sem `skill` é recusada na leitura. Skill ausente, vazia, com
nome inseguro ou grande demais encerra a rodada em erro e não escreve um relatório que pareça
válido. Uma chamada que deu certo registra `skill_loaded` (keen-platypus#389). O padrão do faseado continua ACP. `zero acp` não aceita flag, então `--enabled-tools`, `--exec-profile`, `--tag`, `--session-title`, `--no-completion-gate` e `-o stream-json` só entram quando `KP_HARNESS_TRANSPORT=exec`. Esse argv expõe `read_file,grep,glob,skill` e não passa `--allow-escalation`. `kp-health` e `kp-doctor` falham quando `zero exec --plan --list-tools` não nomeia `skill`; o `kp-doctor` só roda essa sonda quando `KP_HARNESS_CMD` é `zero` (keen-platypus#467). Um `zero context` medido ainda conta 16 tools e 3806 tokens de tools no ACP; esta fatia não afirma economia de tokens. As matrizes padrão `pr` e `base` carregam `review-candidates`, `review-validate`, `review-refute` e `review-second-opinion`: rubricas curtas do estágio, que proíbem tool e fixam a linha de resposta. `second_opinion` só roda depois de um CONFIRMED HIGH ou CRITICAL, numa família de modelo diferente da tabela `templates/kp-review-phased/model-families.json`. Família desconhecida, ou nenhuma outra família, vira UNVERIFIABLE e o relatório diz o motivo. Família externa só entra com `--allow-external-tier` ou `KP_REVIEW_LADDER_ALLOW_EXTERNAL`; sem esse consentimento o diff fica local. A skill interativa `code-review` continua para o agente que roda o wrapper. Depois de editar
`skills/*/SKILL.md`, rode `kp-harness-setup` para a cópia do harness no store do usuário não
divergir no hash (checagem de skill do `kp-health`).

Confirme que a skill de fato carregou (texto específico da skill na transcrição). Flags de linha de
comando não são prova (#102).

---

## 6. Maturidade por plataforma

Suporte de **toolchain** de linguagem para Linux / macOS / Windows / FreeBSD / Solaris está documentado
pelo upstream de Go e FPC (issue #76). Isso **não** é o mesmo que o KP ter sido **executado** em todo
OS.

| Plataforma                                  | Postura do KP                                                                                                                      |
| ----------                                  | -------------                                                                                                                      |
| Linux (CI `ubuntu-latest`, lab do operador) | **Testado** (smoke host-run, bats, wrappers de recon)                                                                              |
| macOS (CI `macos-15`)                       | **Testado** (smoke host-run)                                                                                                       |
| Windows (CI `windows-latest`)               | **Testado** (smoke host-run). Ferramentas de recon (`nmap`, `timeout`) ainda podem precisar de ambiente tipo Unix; veja `SETUP.md` |
| FreeBSD, Solaris                            | **Toolchain / cross-compile + `file(1)`** neste slice. **Comportamento em runtime não verificado** nesses hosts                    |

Rust `kp-notify-webhook`: alvos oficiais Windows/macOS/FreeBSD; Solaris/illumos é mais fraco no
upstream — não assuma build estático classe musl lá sem checar.

Windows PE, Linux ELF, macOS Mach-O (e FreeBSD/Solaris quando taggeados) são como o **dispatcher
Python** escolhe um payload. Smoke de execução no CI é só Ubuntu + Windows + macOS 14.

---

## 7. Por que notify HTTPS é Rust, não FPC

FPC `opensslsockets` é baseado em `dlopen`. Link estático completo (`-Xt`) falha com
`undefined reference to '_DYNAMIC'`. Por isso **`kp-notify-webhook` é Rust** (rustls), não
FPC ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md) item 3). Ferramentas FPC só locais
ainda **linkam dinamicamente** (`TProcess`/sockets caem na mesma classe static-PIE). Detalhes:
[`fpc/README.md`](../fpc/README.md).

---

## 8. Portão de qualidade

Na raiz do repositório: `./scripts/check-all.sh` (espelho completo do CI) ou `--fast` (shellcheck + bats +
gitleaks + testes dos crates rewrite). Hooks: `./scripts/install-hooks.sh`.
