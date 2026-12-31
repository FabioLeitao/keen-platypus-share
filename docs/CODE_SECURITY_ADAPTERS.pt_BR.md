# Adaptadores determinísticos de code-security (`go/kpadapter`)

**English:** [CODE_SECURITY_ADAPTERS.md](CODE_SECURITY_ADAPTERS.md)

Biblioteca de adaptadores para a issue #232 (dev repo issues #232): cada
ferramenta normaliza stdout (ou arquivos de relatório) para o schema de achados do recibo de execução
([`RECEIPT_SCHEMA.md`](RECEIPT_SCHEMA.md)). Os sinais do inventário escolhem quais linhas rodam
([`INVENTORY_SCHEMA.md`](INVENTORY_SCHEMA.md)); `PlanTools` em `go/kp-inventory` é o mapeamento puro.
CLI e orquestração da missão ficam em fatias separadas (#236).

## Kernel de subprocesso do scanner (`ToolExec`)

Repositórios não confiáveis passam por `defaultToolExec` em `go/kpadapter/exec.go` (injetável como `ToolExec`
nos testes). Os adaptadores usam `toolExecOrDefault` para herdar o caminho endurecido em produção.

### Códigos de saída e falhas

| Resultado | `coverage` do adaptador | Observações |
| --- | --- | --- |
| Saída `0` ou `1` com JSON válido | Em geral `completed` | `1` costuma significar achados para ferramentas que usam essa convenção. |
| Saída `≥ 2` ou **negativa** (morte por sinal) | `failed` | `scannerFailedExit` trata `code < 0` e `code ≥ 2` como falha da ferramenta. |
| Prazo/cancelamento de contexto | `failed` | `defaultToolExec` devolve `ctx.Err()` (não saída `-1` com erro nil). |
| Erro de decode JSON | `failed` | Igual ao comportamento anterior. |
| Stdout/stderr acima do limite | `failed` | Saída `2` e erro `output_limit_exceeded` (abaixo). |

`zizmor` usa `zizmorToolFailed` (`code < 0` ou `code != 0`) porque `--no-exit-codes` está ativo; morte por
sinal continua mapeando para `failed`.

### Timeouts e grupos de processo

Cada execução deve usar um `context.Context` limitado (ver `DefaultAdapterTimeout`). Em cancelamento ou
timeout, `defaultToolExec` define `cmd.WaitDelay` (2s) e, em **Unix**, coloca o scanner em um grupo de
processo (`Setpgid`) e mata o grupo (`SIGKILL` em `-pgid`) para que processos filhos não mantenham pipes
abertos. Em **Windows**, só o filho direto é morto (sem job object); filhos podem sobreviver — **não
verificado** no CI Windows deste repositório.

### Allowlist de ambiente

O ambiente do filho é **nega-por-padrão**. Só `PATH`, `HOME`, `TMPDIR`, `TZ`, `LANG` e `LC_*` são copiados
do pai. Segredos, metadados Git e variáveis de proxy/CA **não** passam, a menos que o adaptador adicione
pares `nome=valor` explícitos em `scrubbedEnv` (por exemplo semgrep define `SEMGREP_SEND_METRICS=off`,
`SEMGREP_VERSION_CHECK=0` e limpa `SEMGREP_APP_TOKEN`). Isso evita que `GIT_DIR` / `GIT_INDEX_FILE`
exportados por hooks redirecionem o scan para o repositório errado.

Egressão de rede exige opt-in do adaptador (por exemplo `HTTPS_PROXY` no env extra); o kernel não repassa
proxy por padrão.

### Limites de saída

Stdout limitado a **64 MiB** e stderr a **1 MiB** (`maxToolStdoutBytes` / `maxToolStderrBytes`, ajustáveis
nos testes). Ultrapassar o limite mata o grupo de processo e retorna `output_limit_exceeded`.

### Sondagem de versão da ferramenta

`toolVersion` executa `--version` (ou argv específico) em um diretório temporário vazio (nunca o repo
escaneado nem o CWD do KP), remove ANSI e bytes fora de ASCII imprimível, apara, limita a
`kpreceipt.MaxLenToolVersion` e grava `unknown` quando não resta texto utilizável.

## Semântica de cobertura

O campo `tools[].coverage` do recibo usa cinco estados (ADR-0013). O runner em `go/kpadapter/runner.go`
aplica estas regras por linha planejada:

| Cobertura | Significado | Achados |
| --- | --- | --- |
| `not_applicable` | O inventário **não** produziu `signal_ids` para este adaptador (ou escopo específico ausente, ex.: sem `.github/workflows` para zizmor). **Sem subprocesso.** | Deve ser zero. |
| `not_installed` | Linha aplicável, mas o binário não foi resolvido no PATH do host (`ToolResolver`). **`Run` do adaptador não é chamado.** | Deve ser zero. |
| `completed` | Binário executou e o JSON foi interpretado; exit não zero pode indicar achados (ex.: gitleaks exit 1). | Zero ou mais achados `suspected`. |
| `failed` | Erro de spawn, timeout/cancelamento de contexto, morte por sinal (exit negativo), exit `≥ 2`, limite de saída excedido, falha sem achados parseáveis ou erro de decode JSON. | **Deve ser zero** (validador exige). |
| `not_configured` | O semgrep não tem bundle de regras do operador (`MANIFEST.sha256` ausente no `rules/` padrão do alvo). O processo sai com **5** quando essa é a única lacuna. Complete com `kp-code-security --offline-bundle`. Regras do repositório alvo não são caminho equivalente. | **Deve ser zero**. |
| `skipped` | Reservado para skips do operador/HITL (adaptadores atuais não definem). | — |

Cada linha em `tools[]` copia `signal_ids` do plano do inventário para registrar quais fatos motivaram o adaptador.

## Mapa sinal → adaptador

Implementado em `go/kp-inventory/plan.go` (`adapterSignalIDs`). Nomes na allowlist do host: `AllHostToolNames` /
`schemas/kp-inventory.v1.schema.json`.

| Adaptador | Sinais do inventário (quando aplicável) | Observações |
| --- | --- | --- |
| `antq` | `lang.clojure` (+ variantes com ponto) | Dependências desatualizadas; reporter JSON. |
| `bandit` | `lang.python` | |
| `gitleaks` | Sempre planejado. Todos os sinais exceto `boundary`, ou `tree.files` quando não há nenhum | Uma versão sem o subcomando `git` ou sem `--report-path -` em stdout não é executada (`not_run`), porque gravaria um arquivo chamado `-` no alvo. O JSON de `git .` pode trazer `Commit`. Um commit hex completo é gravado com `exists_at_head` (o caminho existe no HEAD varrido, via `kpgit`). Ele lê só commits: um segredo em arquivo não rastreado, modificado ou no stage não é visto até ser commitado ([limites conhecidos](CODE_SECURITY_KNOWN_LIMITS.pt_BR.md), item 13). **`history only` não significa que o segredo está seguro:** um segredo removido do HEAD continua no histórico do git e exige rotação. A flag só registra se aquele caminho existe no HEAD. |
| `gosec` | `lang.go` | |
| `govulncheck` | `lang.go` | Reachability; fluxo JSON (`finding`). |
| `hadolint` | `iac.dockerfile` | Localiza Dockerfiles no alvo. |
| `kics` | Qualquer sinal `category: iac` | Grava `results.json` em diretório temporário. |
| `osv-scanner` | `lockfile.*` e/ou fallback `manifest.*` | |
| `ruff` | `lang.python` | |
| `semgrep` | Sempre planejado. Todos os sinais exceto `boundary`, ou `tree.files` quando não há nenhum | Bundle do operador via `--offline-bundle`; `MANIFEST.sha256` é verificado (#232). Bundle ausente em repo externo é `not_configured`, não `failed`. |
| `shellcheck` | `lang.shell` | |
| `trivy` | Qualquer sinal `category: iac` | Somente **`trivy config`** (misconfiguração). |
| `grype` | `lockfile.*` e/ou `manifest.*` | SCA do diretório alvo. `GRYPE_DB_AUTO_UPDATE=false`. |
| `oscap` | `host.posture` só com `KP_HOST_POSTURE=1` | Audita o host onde o KP roda, não o repositório. Perfil ou conteúdo SCAP ausente é `not_configured`. |
| `lynis` | `host.posture` só com `KP_HOST_POSTURE=1` | Audita o host onde o KP roda. Relatório sem `hardening_index=` é `failed`. |
| `zizmor` | `ci.github_actions` | Exige `.github/workflows` no disco. |

## Limite honesto (somente stub)

Na fatia B6 (2026-09-26), **os testes de unidade usam `ToolExec` injetado e fixtures JSON** — não binários
reais no CI. No host do executor na fatia:

| Adaptador | Binário real exercido nesta fatia | Observações |
| --- | --- | --- |
| `govulncheck` | **Parcial** [V] | Formato JSON conferido localmente; testes do adaptador usam só fixtures. |
| `gosec` | **Não** | Ausente no PATH; só stub. |
| `hadolint` | **Não** | Ausente no PATH; só stub. |
| `kics` | **Não** | Ausente no PATH; só stub. |
| `trivy` | **Não** | Ausente no PATH; só stub. |
| `grype` | **Não** | Só fixture JSON. |
| `oscap` | **Não** | Só fixture de relatório. |
| `lynis` | **Não** | Só fixture de relatório. |
| `antq` | **Não** | Ausente no PATH; só stub. |

Fatias anteriores (semgrep, gitleaks, osv-scanner, linters, zizmor) seguem o mesmo padrão stub-first;
missões de recibo ponta a ponta continuam em #236.

## Relacionados

- Contrato de inventário: [INVENTORY_SCHEMA.md](INVENTORY_SCHEMA.md)
- Contrato de recibo: [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)
- ADR da missão: [ADR-0013](adr/ADR-0013-code-security-mission-design.md)
