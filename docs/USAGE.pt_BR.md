# Uso do Keen Platypus

**English:** [USAGE.md](USAGE.md)

Guia do operador para a **TUI de recon de segurança** e os **wrappers de CLI**. O Keen Platypus (KP) é um
sidecar local de DevSecOps: recon autorizado em um único host, evidência determinística e, em seguida,
correlação por LLM. **Não** é uma API web, um dashboard nem um scanner multi-tenant.

Instalação e detalhes de toolchain: [TECH_GUIDE.md](TECH_GUIDE.md). Modos de falha:
[TROUBLESHOOTING.md](TROUBLESHOOTING.md). Como instalar o próprio KP:
[deploy/DEPLOY.md](deploy/DEPLOY.md). Notas de configuração humana: [`SETUP.md`](../SETUP.md) (*par pendente*).
Missão copiar e colar: [`QUICKSTART.md`](../QUICKSTART.md) (*par pendente*). Contrato do agente:
[`skills/security-recon/SKILL.md`](../skills/security-recon/SKILL.md).
Argumento de segurança (fronteiras de confiança, Saltzer & Schroeder, OWASP/CWE): [ASSURANCE_CASE.md](ASSURANCE_CASE.md).

A documentação humana usa o inglês como canônico mais espelhos `*.pt_BR.md`, conforme
[ADR-0011](adr/ADR-0011-documentation-policy-bilingual.md) (Proposed). Arquivos de runtime para agentes
(`AGENTS.md`, `skills/*/SKILL.md`) permanecem somente em inglês conforme [ADR-0007](adr/ADR-0007-runtime-docs-english-only.md).

---

## 1. Como você de fato invoca o KP (após #138)

Python é um **dispatcher fino** ([ADR-0008](adr/ADR-0008-polyglot-orchestration-rust-opt-in.md)
item 2): localiza o binário nativo para este OS/arch e executa com `subprocess.run`. **A lógica de missão
nunca fica em Python.**

| Como você instalou                           | O que você digita                                                                                                                                                                                                                                     |
| -----------------                            | -------------                                                                                                                                                                                                                                         |
| `pipx install ./pywrap` a partir de um clone | `kp-recon`, `kp-tui`, `kp-health`, … (console scripts)                                                                                                                                                                                                |
| Trabalhando a partir de um checkout git      | `bin/kp-recon`, `bin/kp-health`, … — **shims Python** para nativos compilados. **TUI:** não há `bin/kp-tui`; após `./scripts/build-operator-native.sh` execute **`./tui/kp-tui`**, ou use a entrada pipx/console `kp-tui` (dispatcher → `tui/kp-tui`) |

Páginas de manual e conclusão Bash (issue **#199**): [man/README.md](man/README.md). Cada
nome em `[project.scripts]` tem `docs/man/<name>.1`. A única página man 5 é `kp-license.5` (caminho JWT
real). Não existe `kp.conf` inventado.

```bash
MANPATH="$(pwd)/docs/man:$(pwd)/docs${MANPATH:+:$MANPATH}" man kp-vuln-scan
source contrib/bash-completion/keen-platypus
```

A conclusão cobre flags e valores enumerados (`--scope diff|full`). Ela **não** completa
hostnames, IPs, CIDR ou alvos URL. `kp-vuln-scan` ainda aceita **um hostname ou IP**.

Ferramentas em cutover (shim Python → nativo compilado):

| Comando                     | Implementação nativa                                                                       |
| -------                     | ---------------------                                                                      |
| `kp-recon`                  | Go (`go/kp-recon/`)                                                                        |
| `kp-layer-c`                | Go (`go/kp-layer-c/`)                                                                      |
| `kp-redact`                 | Go (`go/kp-redact/`)                                                                       |
| `kp-notify-webhook`         | Rust (`rust/kp-notify-webhook/`)                                                           |
| `kp-notify-signal`          | Rust (`rust/kp-notify-signal/`)                                                            |
| `kp-otel`                   | Rust (`rust/kp-otel/`)                                                                     |
| `kp-health`                 | FPC (`fpc/kp-health/`)                                                                     |
| `kp-harness-setup`          | FPC (`fpc/kp-harness-setup/`)                                                              |
| `zero-review`               | Aposentado. Imprime o comando faseado e sai com 2 (keen-platypus#390).               |
| `kp-layer-a`                | FPC (`fpc/kp-layer-a/`)                                                                    |
| `kp-stage45`                | FPC (`fpc/kp-stage45/`)                                                                    |
| `kp-passive-recon`          | FPC (`fpc/kp-passive-recon/`)                                                              |
| `kp-deep-test`              | FPC (`fpc/kp-deep-test/`)                                                                  |
| `kp-sage-triage`            | FPC (`fpc/kp-sage-triage/`)                                                                |
| `kp-lynx-query`             | FPC (`fpc/kp-lynx-query/`)                                                                 |
| `kp-review`                 | A mesma escada faseada de `kp-review-phased`. Um path solto é recusado (keen-platypus#390). |
| `kp-review-phased`          | FPC (`fpc/kp-review-phased/`)                                                              |
| `kp-recon-export`           | FPC (`fpc/kp-recon-export/`)                                                               |
| `kp-recon-export-audience`  | FPC (`fpc/kp-recon-export-audience/`)                                                      |
| `kp-code-review`            | FPC (`fpc/kp-code-review/`)                                                                |
| `kp-code-review-pr-comment` | FPC (`fpc/kp-code-review-pr-comment/`)                                                     |
| `kp-cred-check`             | Go (`go/kp-cred-check/`)                                                                   |
| `kp-publish`                | Go (`go/kp-publish/`)                                                                      |
| `kp-validate`               | FPC (`fpc/kp-validate/`)                                                                   |
| `kp-validate-phased`        | FPC (`fpc/kp-review-phased/`, mesmo binário que `kp-review-phased`; argv seleciona o modo) |
| `kp-vuln-scan`              | Go (`go/kp-vuln-scan/`)                                                                    |
| `kp-template-scan`          | Go (`go/kp-template-scan/`)                                                                |
| `kp-cve-lookup`             | Go (`go/kp-cve-lookup/`)                                                                   |
| `kp-stage4`                 | Go (`go/kp-stage4/`)                                                                       |
| `kp-license-check`          | Go (`go/kp-license-check/`)                                                                |
| `kp-receipt-validate`       | Go (`go/kp-receipt-validate/`)                                                              |
| `kp-inventory`              | Go (`go/kp-inventory/`)                                                                    |
| `kp-baseline`               | Go (`go/kp-baseline/cmd/kp-baseline/`)                                                     |
| `kp-code-security`          | Go (`go/kp-code-security/cmd/kp-code-security/`)                                           |
| `kp-tui`                    | Go TUI (`tui/`)                                                                            |

A partir de um checkout, compile os nativos antes que os shims possam rodar:

```bash
./scripts/build-operator-native.sh   # preferido: PATH limpo + Go/FPC/Rust + tui/kp-tui
# ou: ./scripts/build-native-bins.sh
```

O `build-native-bins.sh` (e o `build-operator-native.sh`, que o chama) grava `bin/.kp-build-stamp`
— um JSON sidecar (não versionado) com o commit do build, flag `dirty` e (carimbo **v2**) a
lista `binaries`: cada item traz `name`, `path` relativo ao repo, `sha256` do arquivo e
`sources` (diretórios cujas mudanças indicam defasagem — ex.: todo `go/` para nativos Go,
`fpc/<ferramenta>/` mais `fpc/common` no FPC). Recompile após mudar código nesses caminhos.
Um `--version` sem operando, em cada nativo desse script, imprime
`kp-build <commit> dirty=<true|false>`. Um build que não rodou o script imprime
`kp-build unknown dirty=unknown`. `kp-cve-lookup --version VER` continua sendo versão de produto.

No checkout, o dispatcher Python pode imprimir **uma** linha em stderr por processo quando o v2
indica mudança nas `sources` desde o commit do carimbo: `kp: aviso: <ferramenta> pode estar
defasado…; rode scripts/build-native-bins.sh`. Use `KP_NO_STALE_WARN=1` para silenciar. Bundles
pipx e carimbos v1 (só commit/dirty) não recebem esse aviso.

Substitua o binário que o shim usa com `KP_NATIVE_BIN=/path/to/binary` (absoluto e executável, ver §8). Guarda-chuva opcional:
`kp kp-recon 127.0.0.1` (entrada pipx `kp`).

**Não** documente “execute o antigo bash `bin/kp-recon`”. Esse caminho não existe mais.

### Baseline code-security (repositório alvo)

Impressões digitais triadas e supressões com validade ficam no **repositório escaneado** (não no repositório do produto KP), por convenção:

- `.kp/code-security/baseline.json`
- `.kp/code-security/suppressions.json`

O `kp-baseline` valida esses arquivos, classifica achados de uma execução como novo / existente / suprimido / supressão expirada (injete o relógio com `--now` em testes) e o **`freeze`** só grava baseline quando o operador executa (`--force` para mesclar em arquivo existente). Não roda durante scans, não chama `git`, e não tem relação com **`CompareBaselineReport`** phased (#212). A impressão digital usa `tool` + `rule_id` + caminho relativo normalizado (sem número de linha); v1 pode fundir símbolos distintos com a mesma regra e caminho. As chaves JSON em baseline e supressões são **sensíveis a maiúsculas/minúsculas**; uma chave que difere só pela caixa em relação ao schema é rejeitada.

```bash
kp-baseline validate .kp/code-security/baseline.json
kp-baseline classify --baseline .kp/code-security/baseline.json \
  --suppressions .kp/code-security/suppressions.json --findings run-findings.json
kp-baseline freeze --findings run-findings.json --out .kp/code-security/baseline.json
```

#### Teto de validade de supressões (`max_suppression_days`, #271-C)

Cada entrada de supressão exige `expires_at` (UTC). Entradas com `expires_at` **além de
`max_suppression_days` a partir do instante da classificação** não são aplicadas: o achado continua
visível, e o `classify` lista a entrada em `beyond_horizon_suppressions` no JSON (com `days_over_cap`)
e sai com código **1**, com `beyond_horizon_suppression_count` em stderr. Entradas expiradas seguem o
comportamento anterior.

O teto padrão é **365** dias quando `.kp/code-security/policy.json` omite o campo. Faixa permitida:
**1–3650**. Ajuste com um inteiro na policy:

```json
{
  "schema_version": "1",
  "mode": "advisory",
  "baseline_path": ".kp/code-security/baseline.json",
  "suppressions_path": ".kp/code-security/suppressions.json",
  "max_suppression_days": 365
}
```

O `kp-baseline validate` em arquivo de supressões aplica o mesmo horizonte (`--root` / `--policy` ou
`--max-suppression-days`), impedindo merge de supressão que o classify ignoraria (por exemplo
`expires_at` muito no futuro). O **`freeze` só grava baseline**, não supressões; supressões entram
via PR normal em `suppressions.json`.

**Renovação:** prolongue uma supressão editando `expires_at` em um PR dedicado. No modelo de confiança
B, a nova validade só vale depois que a mudança estiver na branch de integração (ref confiável), não
só no head de um PR de feature.

#### Validação de candidatos (`--validate-candidates`, #239)

Por padrão, os adaptadores deixam achados em `suspected`. Ative com:

```bash
kp-code-security run --root /path/to/repo --out ./kp-out --validate-candidates
```

Com a flag, `kp-code-security` executa a cadeia `kpcandidate` **depois** dos adaptadores e **antes**
da validação do recibo. Cada achado segue `suspected` → `validating` → (`confirmed` | `dismissed` |
`inconclusive`). O recibo sobe para schema **1.3**, inclui `candidates_summary` e pode trazer
`confirmations[]` em linhas `confirmed` (somente `deterministic` ou `human`).

| Estado | Significado para o operador |
| --- | --- |
| `suspected` | Sinal do scanner; não validado nesta execução (flag desligada ou ignorado). |
| `validating` | Transitório durante os checks (não persiste no recibo final). |
| `confirmed` | Evidência determinística no recibo; nunca só LLM. |
| `dismissed` | Refutado ou baseline/supressão; fora da contagem ativa de gate. |
| `inconclusive` | **HITL** — evidência insuficiente, repro segura desligada ou tentativas esgotadas; ainda conta como achado ativo no modo advisory. |

No máximo **três tentativas registradas por ferramenta prescrita** por candidato. Validadores leem a
**working tree** em `--root`, salvo `--base` (modelo B): política/baseline/supressões já respeitam a
ref base quando configurado; validadores de candidato **ainda não** relêem arquivos do repo só da
base (#271 (dev repo issues #271)).

### Modelo de confiança B — config do repositório a partir da base (#271)

Para **mudanças não confiáveis** (por exemplo um pull request), o KP só trata configuração de scanner e
arquivos de ignore como confiáveis quando vêm da **base de merge** (referência confiável), não do head do PR.
Alterações no head que silenciariam achados não são aplicadas em silêncio; aparecem como achados próprios
(`kp/kp-config-changed`, `kp/scanner-config-changed` ou `kp/suppression-marker-added` via `kp-config-guard`)
ou são ignoradas na classificação contra baseline/supressões.

**Operador revisando uma mudança:** use `kp-review-phased --base <ref>` (pre-PR local) ou garanta que o
pipeline passe essa ref de base como `--trusted-ref` em `kp-baseline classify` / `freeze` e leia
`policy.json` na base ao rodar `kp-code-security` com `--base`. O recibo `--base` do phased review inclui
findings do modelo de confiança quando `.kp/code-security/*` ou outros caminhos do catálogo mudam no diff.

**Contribuidor:** uma supressão ou linha de baseline que você adiciona só no branch do PR **não** é aplicada
na revisão confiável. Para suprimir de forma legítima, faça merge na branch de integração primeiro (um PR
pequeno só com `.kp/code-security/suppressions.json` ou baseline) e depois abra o PR de feature.

Arquivos no **repositório escaneado** cobertos por este modelo hoje:

- `.kp/code-security/baseline.json`
- `.kp/code-security/suppressions.json`
- `.kp/code-security/policy.json`
- `.kp-synthetic-data` (adaptador de privacidade Data Boar — caminhos sintéticos declarados, #235)
- `ruff.toml`, `.ruff.toml` e `pyproject.toml` quando contém `[tool.ruff]`
  ou `[tool.ruff.lint]`.
  Com uma ref de base, o ruff recebe esse arquivo em `--config`. O ruff 0.16
  recusa `--isolated` junto com `--config`, então `--isolated` só entra quando
  a ref de base não tem arquivo de ruff. Um `ruff.toml` que existe só no HEAD
  do PR não é o arquivo que o ruff lê.
- Os outros scanners: o que cada um foi medido carregando da árvore está em
  [SCANNER_CONFIG_LOAD.pt_BR.md](SCANNER_CONFIG_LOAD.pt_BR.md)
  ([English](SCANNER_CONFIG_LOAD.md)).
  Com uma ref de base, o shellcheck recebe `--rcfile` ou `--norc`, e o bandit
  recebe `--ini` desse commit. Um `.shellcheckrc` ou `.bandit` que existe só
  no HEAD do PR não é o arquivo que essas ferramentas leem. O gitleaks recebe
  `-c` e `-i` desse commit e varre um clone bare, então um `.gitleaks.toml`
  ou `.gitleaksignore` que existe só no HEAD do PR não é o arquivo que ele
  lê. O semgrep ignora o `.semgrepignore` da árvore e aplica os padrões
  positivos do arquivo da base. O osv-scanner recebe `--config` e o grype
  recebe `-c` desse commit. Um `osv-scanner.toml` ou `.grype.yaml` que existe
  só no HEAD do PR não é o arquivo que essas ferramentas leem. O zizmor
  recebe `--config` do `zizmor.yml` da base, ou `--no-config` quando esse
  commit não tem o arquivo. Um `zizmor.yml` que existe só no HEAD do PR não
  é o arquivo que o zizmor lê. Um comentário `# zizmor: ignore[...]`
  permanece no workflow. O trivy recebe `--config` e `--ignorefile` desse
  commit (string vazia quando o commit não tem o arquivo). O hadolint recebe
  `--config` do arquivo da base, ou de `ignored: []`, e
  `--disable-ignore-pragma`. O kics recebe `--exclude-gitignore`, e
  `--config` quando a base tem `kics-config.yaml` ou `kics-config.json`.
  Um comentário `# kics-scan disable=` permanece no arquivo escaneado. O
  oscap avalia conteúdo SCAP do host, não a árvore do PR. O lynis roda num
  diretório privado vazio, então um `custom.prf` na árvore do PR não entra
  no caminho de perfil. O antq está ausente aqui; o adaptador passa
  `--reporter=json --no-changes` e nenhum caminho de config. O Data Boar roda
  uma config que o KP escreve, e os globs sintéticos vêm da ref de base.

**Limites honestos:**

- O **primeiro PR** que introduz `.kp/code-security/` não tem versão na base; leituras do modelo de confiança
  tratam arquivos ausentes na base como baseline vazio / sem supressões / política padrão.
- `kp-code-security` pre-PR **sem** `--base` ainda lê política, baseline e supressões da árvore de trabalho
  (adequado ao seu checkout, não para julgar o PR de outra pessoa).
- `kp-baseline classify` / `freeze` sem `--trusted-ref` mantêm o comportamento antigo; a flag é obrigatória
  para revisão de mudança não confiável.
- `kp-code-review --pr` (Pascal) usa essas mesmas cópias da base quando a revisão
  arma a confiança. O semgrep ainda roda um pack de registro (`p/rust`, `p/python`
  ou `p/default`, mais `p/secrets`) e acrescenta `--x-ignore-semgrepignore-files`
  mais um `--exclude` por linha positiva do `.semgrepignore` da base. O gitleaks
  roda `git` num clone bare com `-c` e `-i` desse commit, e só quando
  `KP_CODE_REVIEW_GITLEAKS_JSON` está definido. Um binário cujo `--help` não
  lista `git` não cai para `detect` na árvore de trabalho. Se a cópia da base
  não foi escrita, nenhuma das duas ferramentas roda e a saída é falha. Um
  `kp-code-review` direto, sem essa variável de confiança, ainda lê a árvore.

#### `.kp-synthetic-data` (adaptador de privacidade)

Na raiz do repositório, um **array JSON de caminhos com barra** relativos ao repo (sem curingas) declara
arquivos cujos hits do Data Boar são dados sintéticos revisados pelo operador:

```json
["testdata/kp235_probe.csv", "fixtures/synthetic/demo.csv"]
```

Regras (fail-closed — manifesto inválido falha o adaptador com `coverage: failed`, nunca ignore silencioso):

- No máximo **64** entradas; cada entrada com no máximo **256** bytes.
- Cada caminho deve ser relativo ao repo (sem `/` inicial, sem segmentos `..`).
- Cada caminho deve incluir um segmento exatamente `testdata`, `fixtures` ou `seeds` (não pode cobrir
  diretórios de dados de produção).
- Curingas (`*`, `**`) são rejeitados.

O casamento usa semântica `path` com barra (portável entre SOs). Achados casados permanecem no recibo para
auditoria com `rule_id` `boar/<pattern>.synthetic` e `tool` `data-boar`; só esses achados de privacidade
são excluídos de `ActiveFindings()` / gate de veredito (#235).

Com **ref de base confiável** configurada, o manifesto é lido apenas de
`git show <base>:.kp-synthetic-data`; arquivo ausente na base significa nenhum caminho sintético declarado.
A cópia no head do PR é ignorada para gate.

### `kp-code-security` (execução pre-PR)

Missão code-security determinística: `kp-inventory` → plano de ferramentas → scanners `kpadapter` →
`receipt.json` mais `report.md` e `report.sarif` em `--out`. Cada execução também grava
`modules/<module>.json` — um recibo de run válido por módulo especializado (schema **1.5**, com
`run_id` derivado e os mesmos `base_sha` / `head_sha` do agregado). O `receipt.json` na raiz de
`--out` continua sendo o agregado da run inteira (schema **1.4** quando há metadados de módulo);
use-o para gate/veredito e os arquivos em `modules/` para auditoria por módulo. A política padrão é
**advisory** (`.kp/code-security/policy.json`); o modo gate só bloqueia quando configurado.

```bash
kp-code-security run --root /caminho/do/repo --out ./kp-out
kp-code-security run --root /caminho/do/repo --out ./kp-out --base origin/main
kp-code-security run --root /caminho/do/repo --out ./kp-out --validate-candidates
kp-code-security run --root /caminho/do/repo --out ./kp-out --budget-seconds 600 --max-parallel 4
kp-code-security report --receipt ./kp-out/receipt.json
```

`--budget-seconds N` limita o tempo de parede para execução dos adapters (`0` = sem prazo, o padrão).
Quando o orçamento acaba antes de uma ferramenta rodar, ela entra no recibo como
`coverage: not_run` com `coverage_reason: budget exhausted`; a run fica **incomplete** (saída **4**),
como outras lacunas de cobertura — não é um advisory limpo. Ferramentas já em execução podem
terminar ou ser canceladas conforme o paralelismo e o adapter.

`--max-parallel N` limita quantos adapters podem rodar ao mesmo tempo (`0` ou `1` = sequencial, o
padrão). Valores maiores podem reduzir o tempo de parede em máquinas capazes; não dispensam o
orçamento.

**Escopo de arquivos (padrão):** adapters e `kp-inventory` varrem só caminhos rastreados ou não
rastreados mas não ignorados (`git ls-files -co --exclude-standard`) quando `--root` é a raiz de
um repositório git. Árvores ignoradas (`.venv/`, diretórios privados do operador, etc.) ficam de
fora para evitar timeout do `bandit` e findings em caminhos gitignored. Fora de um repo git, o
walk ignora diretórios de ambiente comuns (`.venv`, `venv`, `node_modules`, `.git`, `vendor`). A
regra e a contagem de arquivos aparecem em `report.md` e na linha de resumo no stderr após `run`.
Use `--include-ignored` para incluir caminhos ignorados (opt-in, nunca o padrão).

A falha de um único scanner ou um finding com `location.path` inválido **não** aborta a run
inteira. Ferramentas com falha entram em `tools[]` com `coverage: failed`, um `coverage_reason`
limitado e `version` obtida com melhor esforço (ou `unknown`). Findings cujo caminho não pode ser
normalizado para um path relativo ao repo sob `--root` são descartados e a ferramenta emissora é
marcada como `failed` com um `coverage_reason` como `N finding(s) dropped: invalid location path`.
A run ainda grava `receipt.json` e sai com **4** quando a cobertura está incompleta porque uma
ferramenta falhou, está ausente, não está autorizada ou não rodou (como na exaustão de orçamento).

Semgrep sem bundle de regras do operador fica `coverage: not_configured`, não `failed`. A run ainda
grava o recibo e sai com **5**. O stderr e o `report.md` dizem como completar: `kp-code-security
--offline-bundle` (bundle do operador; `MANIFEST.sha256` é verificado). Regras que vêm no
repositório alvo não são caminho equivalente. Confie nelas só quando você confia nesse repositório.
Um repositório hostil pode trazer regras vazias e parecer completo. O `kp-health` verifica o
substrato do host; ele não fornece esse bundle. A saída **4** é falha de ferramenta. A saída **5**
é só essa lacuna de configuração.

Um repositório com Dockerfile ou outra infraestrutura como código mantém `hadolint`, `kics` e
`trivy` aplicáveis. O `kp-code-security` procura cada um no `PATH`. Binário ausente permanece
`coverage: not_installed`, `Verdict()` permanece `incomplete` e a run sai com **4**. Essa lacuna é
cobertura real, não um pulo opcional. O [SETUP.pt_BR.md](../SETUP.pt_BR.md) registra como colocar os três
binários no `PATH` para uma run que possa completar essas ferramentas.

Códigos de saída: `0` advisory ok; `1` falha de gate (achados acima do limite); `2` uso; `3` recibo
inválido; `4` run incompleta (ferramenta falhou, ausente, não autorizada ou não rodou — nunca
tratada como limpa); `5` incompleta só porque uma ferramenta está `not_configured` (semgrep precisa
de `--offline-bundle`).

`--dev-trust-working-tree-manifest` (somente desenvolvimento local) lê `.kp-synthetic-data` do checkout quando `--base` está omitido; o padrão é fail-closed (manifesto ignorado).

#### Bundle offline (operação air-gapped, opt-in)

Sem `--offline-bundle`, o comportamento é o de uma run com rede. Com um diretório de bundle preparado, o `kp-code-security` carrega e verifica o bundle **antes** de qualquer adapter: `metadata.json` (JSON estrito), cada caminho listado permanece dentro do bundle (sem traversal nem escape por symlink) e o `sha256` de cada entrada precisa bater. Bundle inválido é erro de uso/integridade (saída não zero, sem varredura parcial, sem `receipt.json`).

```bash
kp-code-security run --root /caminho/do/repo --out ./kp-out --offline-bundle /caminho/do/bundle
```

O bundle fornece regras Semgrep fixadas. Na hora do scan o adaptador confere `rules/MANIFEST.sha256` do mesmo modo que confere uma árvore de regras que vem com o KP. Essa checagem não é o diretório `rules/` do repositório que está sendo escaneado. O bundle também fornece um snapshot local de vulnerabilidades OSV para o modo offline do `osv-scanner`. O recibo pode incluir `snapshot_ages[]` (schema **1.4**): cada linha nomeia o snapshot, o tipo (`rules` ou `vulndb`), `captured_at` (RFC3339 UTC) e `age_seconds` no fim da run. O KP **só reporta** idades; cadência de atualização e idade máxima aceitável são política do operador.

Dados offline de vulnerabilidade ausentes, corrompidos ou inutilizáveis não podem parecer varredura limpa: espere `coverage: failed` ou `not_installed` com `coverage_reason` explícito (por exemplo quando o `osv-scanner` não encontra base offline utilizável no layout de cache do bundle). Cada `sha256` do bundle cobre só o arquivo único listado na linha (o snapshot vulndb é cache em nível de diretório com zips por ecossistema, não um blob único com hash); `metadata.json` não é assinado. O KP **não** distribui binários de scanners (`semgrep`, `osv-scanner`, etc.); prepare-os no host como qualquer outra ferramenta. `kp-install` e o setup do harness assumem rede e não são voltados a hosts air-gapped.

##### Pacote de regras do operador e licença

O Keen Platypus é BSD-3. As regras do registry público do Semgrep estão sob a
[Semgrep Rules License v1.0](https://github.com/semgrep/semgrep-rules/blob/develop/LICENSE),
que não é uma licença open source. O KP não vendoriza nem empacota essas regras, e elas não
entram nesta árvore git. O operador monta o bundle com regras que tem direito de usar: regras
que ele escreve, os YAML que o KP autorou em `rules/semgrep/` (BSD-3, não copiados do registry),
ou regras do registry que ele baixa e usa sob essa licença, fora deste repositório.

Um diretório `rules/` dentro do repositório que está sendo escaneado não é este bundle. O
parágrafo da saída 5 em `kp-code-security` (execução pre-PR) diz a mesma regra: confie nas
regras do repositório alvo só quando você confia nesse repositório. Um repositório hostil pode
trazer regras vazias e parecer completo.

##### Montar `rules/` e `MANIFEST.sha256`

`go/kpoffline/testdata/bundle/v1` é o formato que `kpoffline.Load` aceita. Um bundle só de regras
precisa de três peças:

1. Arquivos regulares em `rules/semgrep/`. O loader recusa symlink.
2. `rules/MANIFEST.sha256`, no formato do `sha256sum`: 64 hex minúsculos, dois espaços, e um
   caminho relativo ao diretório `rules/` (`semgrep/example.yaml`). Linha em branco e comentário
   `#` são ignorados. Todo arquivo regular em `rules/semgrep/` precisa aparecer. Linha ausente,
   hash divergente, `..` ou caminho absoluto falha fechado. O manifesto não lista a si mesmo.
3. `metadata.json` na raiz do bundle. JSON estrito, sem campo desconhecido. `bundle_version`
   preenchido. `created_at` e `captured_at` são timestamps RFC3339 com sufixo `Z`. A única
   entrada `rules` aponta para `rules/MANIFEST.sha256` e guarda o SHA-256 desse arquivo de
   manifesto. O `Load` confere esse digest e usa o diretório do manifesto como raiz das regras.
   Uma entrada `vulndb` continua opcional; o parágrafo acima cobre isso.

```bash
BUNDLE="${HOME}/kp-semgrep-bundle"
mkdir -p "$BUNDLE/rules/semgrep"
# Copy rules you may use into "$BUNDLE/rules/semgrep/".
# YAML under rules/semgrep/ in a keen-platypus checkout is BSD-3.
# Do not commit Semgrep registry rules into the keen-platypus tree.

(
  cd "$BUNDLE/rules"
  find semgrep -type f -print0 | LC_ALL=C sort -z | while IFS= read -r -d '' rel; do
    sha256sum "$rel"
  done > MANIFEST.sha256
)

manifest_sha=$(sha256sum "$BUNDLE/rules/MANIFEST.sha256" | awk '{print $1}')
stamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cat > "$BUNDLE/metadata.json" <<EOF
{
  "bundle_version": "1",
  "created_at": "${stamp}",
  "entries": [
    {
      "name": "operator-rules",
      "kind": "rules",
      "path": "rules/MANIFEST.sha256",
      "sha256": "${manifest_sha}",
      "captured_at": "${stamp}"
    }
  ]
}
EOF

kp-code-security run --root /caminho/do/repo --out ./kp-out --offline-bundle "$BUNDLE"
```

O `sha256sum` imprime os dois espaços que a checagem exige. Mantenha os caminhos das regras sem
quebras de linha.

Códigos de saída: `0` advisory OK; `1` falha de gate (achados acima do limite); `2` uso; `3` recibo
inválido (`report`); `4` execução incomplete (falha de cobertura/ferramenta; nunca tratada como clean).
Exige checkout git em `--root` para SHAs de snapshot (ref base #233 opcional).
Lacunas conhecidas desta release: [CODE_SECURITY_KNOWN_LIMITS.pt_BR.md](CODE_SECURITY_KNOWN_LIMITS.pt_BR.md).

#### Agendamento periódico (timer local, desabilitado por padrão)

Varreduras do repositório inteiro usam `--surface periodic` (sem `--base`). Mantenha o histórico
fora do repositório com `--history-dir` (por repo, por exemplo em
`$XDG_STATE_HOME/kp-code-security/<instância>/history`).

**Dedup de propostas entre runs:** com `--history-dir`, `proposals.json` lista só fingerprints
nunca propostos em runs anteriores desse diretório de histórico (`cross_run_dedup`: `history`).
Achados já propostos aparecem em `already_proposed` com o `first_proposed_run_id` do índice
(nada fica oculto). Achados que entram no baseline ou em supressão ativa deixam de ser propostos
(regras de classify existentes). Sem `--history-dir`, cada run periódico não tem memória entre
execuções (`cross_run_dedup`: `none`) e pode repetir as mesmas propostas.

Os unit templates estão em `templates/systemd/` (`kp-code-security-periodic@.service` e
`.timer`). São units de **usuário**: o nome da instância é o **caminho do repositório escapado**
(`systemd-escape --path`), e cada instância tem estado próprio em
`$XDG_STATE_HOME/kp-code-security/<instância>/` (saída e histórico não misturam repositórios).

```bash
escaped="$(systemd-escape --path "/caminho/do/repo")"
mkdir -p ~/.config/systemd/user
cp templates/systemd/kp-code-security-periodic@.service ~/.config/systemd/user/
cp templates/systemd/kp-code-security-periodic@.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now "kp-code-security-periodic@${escaped}.timer"
systemctl --user list-timers 'kp-code-security-periodic@*'
```

O `ExecStart` do template usa `%h/.local/bin/kp-code-security` (mesmo layout do `kp-install`).
Hosts air-gapped precisam preparar o binário localmente; `kp-install` / setup do harness assumem rede.

**Cron** equivalente (sem systemd; ainda sem shell envolvendo o KP):

```bash
0 3 * * * "$HOME/.local/bin/kp-code-security" run --surface periodic --root /caminho/do/repo --out "$XDG_STATE_HOME/kp-code-security/$(systemd-escape --path /caminho/do/repo)/run" --history-dir "$XDG_STATE_HOME/kp-code-security/$(systemd-escape --path /caminho/do/repo)/history"
```

Notificações opt-in (`--notify webhook` ou `--notify signal`) chamam `kp-notify-webhook` /
`kp-notify-signal` diretamente (sem shell). A mensagem traz veredito, contagens e só o caminho
relativo de `proposals.json`. O resultado fica em `<out>/delivery.json` (`not_attempted` quando
não há credenciais). Falha de notify não altera o código de saída da varredura.

---

## 2. TUI (Estágios 1–4.5 + Estágio 5 opcional)

```bash
# pipx (ou qualquer console script no PATH)
kp-tui

# checkout — compile primeiro, depois execute o binário Go (não fica em bin/)
./scripts/build-operator-native.sh
./tui/kp-tui
```

O KP é uma **CLI de recon com TUI Bubble Tea**, não um serviço. Não há porta HTTP padrão.

1. **Seletor de missão** — security-recon vs code-review (`h`/`l` ou setas, Enter).
1. **Alvo** (recon) — um host; Enter inicia o Estágio 1 (`kp-recon`).
1. **Fases** — `←` / `→` (ou `h` / `l`). Avançar para a direita até o Estágio 2 executa `kp-vuln-scan`; até o

   Estágio 3 executa `kp-cve-lookup --batch`; até publicar executa `kp-publish` quando as entradas estiverem prontas.

1. **Achados** — `↑` / `↓` (ou `k` / `down`). **`j` julga o achado selecionado** via

   `kp-validate-phased <target> --finding <line> --answer-only` (harness/ACP — a TUI não tem
   cliente de modelo direto). Apenas resposta vazia; não re-julga.

1. **Estágio 4.5** — Validation Agent (Layer C + Layer A) está na faixa de fases; equivalentes de CLI

   abaixo. Não pule a Layer C.

1. **Painel legado** — **`S`** ainda confirma `kp-deep-test` (exige `strix` local). Setas nunca

   iniciam esse painel. O Estágio 5 documentado é o `kp-striker` na §3.

1. **`q` / Esc / Ctrl+C** — sair (durante revisão faseada, também encerra o grupo de processos do
   `kp-review-phased`).

A TUI chama os **mesmos wrappers** que a CLI e **não tem cliente de modelo**. Painéis de recon
ainda truncam no início (`truncateForPanel`). **Revisões faseadas (PR / `--base`)** usam
`kp-review-phased --json-out` (relatório legível por máquina; veja
`docs/PHASED_REVIEW_REPORT_SCHEMA.pt_BR.md`) em vez de interpretar stdout. Durante a execução, o
painel mostra **faixa de estágios** (1 / 1.5 / 2 / 3 / 4), arquivo/alegação atual, **linhas
condensadas** de chamadas ao harness (sem ids ACP crus), notas deduplicadas, tempo decorrido e o
**caminho do log desde o início**; `↑`/`↓` rolam o painel. O log é criado de forma exclusiva no
início e recebe append ao vivo em
`${XDG_STATE_HOME:-$HOME/.local/state}/kp/tui-runs/<missão>-<UTC>.log` (`0600`, diretório `0700`).

Depois da execução, a **vista de resultado** traz badge (`ACHADOS n`, `LIMPO`, `SEM VEREDITO`,
`ERRO`), contadores e lista de achados (`↑`/`↓`, chips de severidade, tags `no diff` / `fora do
diff`). **Enter** abre detalhe; **`l`** abre o log bruto; **`r`** mostra/oculta refutadas. **Postagem
opt-in:** **`c`** pré-visualiza comentário inline de achado **confirmado** no diff via
`kp-code-review-pr-comment --from-report … --finding … --dry-run`; **`P`** confirma (repo/PR sempre
do relatório). **`S`** pré-visualiza resumo; **`P`** publica. Fora do diff não aceita **`c`** (use
**`S`**). A TUI nunca chama `gh` diretamente.

**Missão code-review** — três entradas:

1. **Caminho local** — `kp-code-review` e tier-0; **`j`** não chama `kp-review`; mostra uma linha
   apontando para as entradas faseadas.
2. **Strong PR review** — owner/repo + número do PR (placeholders são dicas; vazio mostra erro na
   tela). Roda `kp-review-phased --provider ladder` com `--allow-external-tier` só se **Ctrl+E**
   estiver ligado (padrão desligado; estado `tier externo: NÃO/SIM`). Escada via
   `KP_REVIEW_LADDER_PROFILES` ou perfil ativo do harness quando vazio.
3. **Revisão antes do PR (`--base REF`)** — ref git digitada no worktree atual; mesmo toggle,
   streaming, cauda e log que o strong PR.

**Cenário — abrir a TUI a partir de um clone após compilar os nativos:**

```bash
./scripts/build-operator-native.sh
./tui/kp-tui
# Escolha security-recon → informe um host → aguarde a saída do painel do Estágio 1 (truncada se longa).
```

---

## 3. Pipeline de CLI (host único autorizado)

Cada wrapper de estágio de recon recebe **um** alvo (ou flags que ainda se ligam a um host). CIDR,
listas e curingas são rejeitados (`REJEITADO` em `kp-recon`). Nunca chame `nmap` / `nikto`
diretamente para uma missão KP.

### Estágio 0 — portão pré-scan

```bash
kp-health --target 127.0.0.1 --port 443 --https
```

Exit 0: o alvo responde. Diferente de zero: pare. `kp-health` **sem** `--target` sonda **sua
máquina** (toolchain), não o alvo do scan. `--json` adiciona um objeto `inference`:
`backend`, `endpoint`, `reachable`, `model`, `num_ctx_loaded`, `slots_total`,
`slots_busy`, `queue_depth`, `notes`. `reachable` pode ser JSON `null` quando o
endpoint configurado não está em loopback/espaço privado (sem sonda; veja #261). Slots
permanecem null quando o backend não os expõe.

Auto-detecção (`KP_INFERENCE_BACKEND=auto`, padrão) tenta Ollama `GET /api/ps`
em uma base **local** de `KP_OLLAMA_URL` / `OLLAMA_URL` (padrão
`<http://127.0.0.1:1143>4`), depois OpenAI-compatible `GET /v1/models` em
`KP_OPENAI_BASE_URL` ou na mesma base truncada. Substitua com
`KP_INFERENCE_BACKEND=ollama|openai-compat|llama-server`. Bases podem incluir a
URL completa de chat; kp-health remove `/v1/chat/completions` ou `/v1` antes de sondar
(nenhum prompt é enviado). URLs não locais nunca são buscadas.

`ollama list` ainda reporta o daemon CLI do Ollama. Quando `inference.reachable` é
true via outro backend (`openai-compat`, `llama-server`), falha em `ollama list` é
**info**, não **fail**. Quando nenhum backend de inferência está acessível, falha em `ollama list`
permanece **fail** e o código de saída é diferente de zero.

`KP_INFERENCE_FIXTURE` é um arquivo de teste, não o caminho de produção.

Em um checkout, o modo substrato também lê `bin/.kp-build-stamp` quando existir. O **v2**
verifica cada binário listado: defasado se o arquivo falta, o sha256 difere do carimbo ou
`git diff` do commit do carimbo até `HEAD` toca as `sources` daquele binário (commits só de
docs não defasam nativos). Há uma linha **`[warn] native-build-stamp`** por binário defasado
(`carimbo=` / `HEAD=` abreviados e até três caminhos alterados), ou **`[info]`** quando tudo
está alinhado. **v1** (sem array `binaries`) mantém a regra grossa: `commit` ≠ `HEAD`. Nada
disso altera o código de saída. Sem arquivo de carimbo, **`[info]`** sugere
`scripts/build-native-bins.sh` — não é aviso.

O modo substrato também reporta o **harness** configurado (`KP_HARNESS_CMD`, padrão `zero` no
`PATH`): caminho absoluto e a primeira linha de `--version`. A mesma resolução escreve um
recibo `kp-harness:` (caminho, versão, sha256) e, quando `kp-otel` envolve o processo, esses
três campos no span. `KP_HARNESS_SHA256`, quando definido, precisa coincidir com o arquivo
resolvido; ausente, não há pin. Em seguida roda
`<harness> providers list --json` (somente leitura; sem `providers use` / `add` / `setup`). Cada
provider vira uma linha de check com kind, model, **só o host** (de `baseUrl`, nunca
path/query), flag active e se há chave configurada (`sim` / `não` — só booleanos, nunca
material de chave). Host local cuja tag está no `ollama list` é **`ok`**. A mesma tag
ausente é **`fail`** com o provider ativo e **`warn`** (apontando o `kp-doctor`) quando ele
não está ativo. Se o próprio `ollama list` falha, essa tag local fica **`warn`**
(`ollama list indisponível; tag não confirmada`) e o exit do processo não muda, porque só
uma linha **`fail`** altera o exit. Modelo com `/`, ou sem model, não é tag do Ollama e
continua **`ok`**. Hosts externos continuam **`info`**.
Quando o provider **ativo** aponta para host externo, **`[warn] harness-provider-active`**
lembra que chamadas
nuas do harness sem perfil explícito saem desta máquina; ferramentas do KP escolhem perfil por
chamada (`--profile` / `ZERO_PROVIDER`), outras ferramentas não. Falha ou JSON ilegível em
`providers list` fica só em **`[info]`** e não falha a execução.

```bash
kp-health --json
kp-health --install-missing          # TTY: [s/N]; CI precisa de --yes ou KP_INSTALL_CONFIRM=1
kp-health --install-missing --dry-run
kp-health --mark-scan-ok
kp-status --json                     # foto desta máquina; exit 0 quando a foto sai
kp-doctor --json                     # controle declarado contra o que este host impõe; exit 1 na contradição
```

`kp-status` não sonda alvo e não instala. `kp-doctor` fica com o hash da skill, a sombra de PATH, a tag de perfil em loopback ausente no `ollama list` (uma linha por tag), e a linha do cliente Pipelock. Toda sonda do harness usa `KP_HARNESS_CMD` (padrão `zero`). A regra de versão só existe para harness conhecido: o `zero` precisa de `X.Y.Z >= 0.13.0` (timeout de header e usage no ACP, Twigpine/zero#1106 e #1137, tag `v0.10.0`) ou do sufixo legado `hdrtimeout`/`acpusage`. Outro harness vira **`info`** com a linha do `--version`: usage e timeout de header só se confirmam pelo relatório (`tokens=n/d` indica falta de usage). Sondas de capacidade sem modelo: `<harness> acp --help` precisa sair 0 com a ajuda do próprio subcomando, e `<harness> <sub> --help` também, quando `KP_HARNESS_EXEC_SUBCOMMAND` está definido; saída 0 com a ajuda da raiz é **`info`**. Com o `zero`, roda ainda `zero exec --plan --list-tools` (sem modelo) e falha quando a tool `skill` não está visível (keen-platypus#393); o `kp-health` faz a mesma sonda, também só para o `zero`; com qualquer outro harness `harness-tools` é **`info`** (keen-platypus#467, #469). Com outro harness, a checagem do `skills.lock` é **`info`**: esse lock é do zero. A escada phased continua em ACP; essa sonda não troca o transporte. Binário do checkout que perde o `PATH` para outro arquivo vira **`warn`** no `kp-health`, com os dois caminhos. Pipelock ausente é info, salvo `KP_PIPELOCK_REQUIRED=1`. Doctor limpo não libera execução de skill.

`grype` é SCA do diretório alvo e `--install-missing` oferece o pacote quando o binário falta. `oscap` e `lynis` auditam o host onde o KP roda, não o repositório. Ficam desligados sem `KP_HOST_POSTURE=1`, que também liga a instalação deles. Sem a variável, health e doctor imprimem uma linha info com o interruptor. O conteúdo SCAP é `KP_OSCAP_CONTENT` ou `/usr/share/xml/scap/ssg/content`. Perfil ou conteúdo declarado e incompleto falha o `kp-doctor` só com a postura ligada. Pacotes: brew `grype` / `lynis` / `openscap`; apt e dnf `lynis` e `openscap-scanner`; conteúdo no apt `ssg-base` (derivada Debian: `ssg-debderived`); dnf `scap-security-guide`. O apt não tem pacote `grype`. O KP não roda script de instalação baixado.

**Cenário — substrato OK, depois pré-scan de um host de lab antes do nmap:**

```bash
kp-health --json | jq '.inference.reachable'    # sua máquina / backend de inferência
kp-health --target 192.168.1.10 --port 443 --https
echo $?   # 0 → prossiga para kp-recon; diferente de zero → pare (veja TROUBLESHOOTING.md)
```

### Estágio 1 — recon (Go, via shim Python)

```bash
kp-recon 127.0.0.1 | tee recon.txt
```

`kp-recon` escreve o nmap só no stdout. Ele não cria o arquivo que `--nmap-output` espera.
Grave esse stdout (`tee` ou redirect) e passe o mesmo arquivo ao estágio 2 e ao template scan.
Um pipe também alimenta o parser, porque essas ferramentas leem stdin quando ele é um pipe:

```bash
kp-recon 127.0.0.1 | tee recon.txt
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt
kp-template-scan 127.0.0.1 --nmap-output recon.txt
# equivalente para o vuln-scan quando o arquivo não é necessário:
kp-recon 127.0.0.1 | kp-vuln-scan 127.0.0.1
```

Sem uma transcrição legível do estágio 1, o stderr avisa e o scan usa as dez portas web padrão.

O IP de um container podman rootless não é roteável a partir do namespace de rede do host. O mesmo comando de alvo único só alcança esse IP dentro de `podman unshare --rootless-netns`. A checagem de alvo único continua rejeitando CIDR, listas e curingas.

Executa **RDAP** público primeiro (bootstrap IANA + HTTPS JSON; omitido para loopback/RFC1918),
depois `nmap -sV --open --script "default and safe"` sob `timeout`, depois `kp-redact`
(fail-closed). Env: `KP_RECON_NMAP_TIMEOUT` (segundos, padrão **60**);
`KP_RECON_RDAP_TIMEOUT` (padrão **15**); `KP_RECON_RDAP=0` desabilita RDAP.
Alias obsoleto: `KP_ZERO_RECON_NMAP_TIMEOUT`. Ferramentas FPC que invocam `kp-recon` por dentro
(`kp-validate`, `kp-validate-phased` sem `--finding`) respeitam **`KP_RECON_BIN`**: caminho
absoluto para o binário `kp-recon`; se não definido, usa o nativo do repositório em
`go/kp-recon/` (não um shim homônimo no `PATH`). Ferramentas FPC de review que chamam
**`kp-code-review`** na Etapa 1 (`kp-review`, `kp-review-phased`, `kp-issue-triage`) respeitam
**`KP_CODE_REVIEW_BIN`** com as mesmas regras de caminho absoluto; sem override, usa
`fpc/kp-code-review/kp_code_review`. Timeout imprime `[!] nmap: timeout …`
e **por si só** não significa que o wrapper travou. Erros HTTP de RDAP imprimem `[!] rdap:`
e **não** abortam o nmap.

Execução registrada em lab (2026-09-10, `QUICKSTART.md`): localhost precisou de
`KP_RECON_NMAP_TIMEOUT=280`; inventário incluiu OpenSSH **9.6p1** na 22 e nginx **1.31.4** na 80
entre outras portas abertas.

### Estágio 2 — vuln-scan (Go, via shim Python)

```bash
kp-vuln-scan 127.0.0.1 --nmap-output recon.txt | tee vuln.txt
```

`recon.txt` é o stdout de `kp-recon` (veja o estágio 1). whatweb (se instalado), `curl -I`, nikto nas portas dessa transcrição (ou nas dez portas web padrão quando a transcrição falta).
Timeouts: `KP_VULN_SCAN_{WHATWEB,CURL,NIKTO,PANEL,TLS}_TIMEOUT` (padrões 20 / 8 / 120 para
os três primeiros). Redação de segredos é integrada via `kp-redact`.

Verificação TLS em fio opt-in (**nunca padrão**):

```bash
kp-vuln-scan 127.0.0.1 --tshark-tls-verify --nmap-output recon.txt
# ou: KP_VULN_SCAN_TSHARK=1 kp-vuln-scan 127.0.0.1
```

Precisa de `CAP_NET_RAW` / grupo wireshark; privilégio de captura ausente **pula** essa checagem, não
aborta o estágio inteiro.

### Estágio 2 Nível 2 — tshark passivo (`kp-passive-recon`, FPC)

Wrapper direto de `tshark`. **Nunca** via `zero`. Interface é argv (não interpolada em shell):

```bash
kp-passive-recon lo 3
# iface obrigatória; contagem opcional de pacotes → tshark -c
```

A saída é `tshark -T fields` (`frame.number`, `frame.protocols`, `ip.src`, `ip.dst`) — não
`-T json`. Zero pacotes é falha dura. Privilégio no host: [TROUBLESHOOTING.md](TROUBLESHOOTING.md)
(*kp-passive-recon*). Env: `KP_TSHARK_BIN`, `KP_PASSIVE_RECON_TIMEOUT_MS`.

### Estágio 2b — checagem única de credencial (Go, somente opt-in)

```bash
bin/kp-cred-check --target 127.0.0.1 --path /login \
  --user USER --password PASS --confirmo-teste-unico [--allow-http]
```

Um POST, sem wordlist. Confirme com `--confirmo-teste-unico` ou `KP_CRED_CHECK_CONFIRM=1`.
Esquema padrão HTTPS. Exit **4** = lockout/rate-limit — não repita automaticamente.

### Estágio 2c — template scan (Go, wrapper irmão; não nomeado Nuclei)

Templates YAML determinísticos contra **um** host. O wrapper sempre passa `-no-interactsh` e
`-disable-update-check`. Templates vêm de um **diretório local fixado**
(`templates/kp-template-scan/` ou `--templates` / `KP_TEMPLATE_SCAN_TEMPLATES`) — catálogo vazio
falha fechado (sem download do GitHub). Cada arquivo YAML é parseado e rejeitado a menos que suas **chaves raiz**
estejam na allowlist estrutural (`id`, `info`, `http`, `dns`, `ssl`, `tcp`, `variables`,
`requests`) e não contenha construtos executáveis (`code`, `javascript`, `headless`, `exec`,
…); veja [ASSURANCE_CASE.md](ASSURANCE_CASE.md) (*pickle vs safetensors*). Checksum do binário Nuclei:
`go/kp-template-scan/nuclei.lock.json`.
Checagem opcional em fio: `KP_TEMPLATE_SCAN_TSHARK_EXFIL=1` captura DNS (`udp/tcp 53`) durante o
scan (iface `KP_TEMPLATE_SCAN_TSHARK_IFACE`, padrão tenta `any` depois `lo`; duração
`KP_TEMPLATE_SCAN_TSHARK_DURATION_SEC`, padrão 20; bats usam 1). Resumo em stderr:
`DNS queries: N`, mais `EXFIL:` se um nome corresponder a Interactsh/OAST **ou** agulhas de update-check
(`github.com`, `projectdiscovery.io`). Captura que falha ao iniciar permanece silenciosa. Um tshark que sai depois de iniciar imprime `captura NAO ativa` no stderr, e o scan omite a linha `nenhum domínio bateu`.
**Pin sha256** do Nuclei para cada GOOS: `go/kp-template-scan/nuclei.lock.json` (release **v3.11.1**, hashes de binário medidos pelo operador). Pin ausente ou divergente falha fechado. `KP_TEMPLATE_SCAN_SKIP_BIN_PIN=1` desliga o pin e imprime um aviso em stderr a cada uso.
O pin é o sha256 do binário oficial do release. Um build local (`go install`) nunca bate.

Para prover esse binário sem substituir o `nuclei` que já está no `PATH`:

```bash
mkdir -p "$HOME/.local/opt/nuclei-v3.11.1"
cd "$HOME/.local/opt/nuclei-v3.11.1"
gh release download v3.11.1 -R projectdiscovery/nuclei \
  -p 'nuclei_3.11.1_linux_amd64.zip' -p 'nuclei_3.11.1_checksums.txt'
sha256sum -c --ignore-missing nuclei_3.11.1_checksums.txt
unzip -o nuclei_3.11.1_linux_amd64.zip nuclei
sha256sum nuclei
# compare esse digest com linux/amd64 em go/kp-template-scan/nuclei.lock.json
export KP_TEMPLATE_SCAN_NUCLEI_BIN="$HOME/.local/opt/nuclei-v3.11.1/nuclei"
```

Escolha o asset do GOOS/GOARCH do host. Deixe o `nuclei` do `PATH` intacto.

Em 2026-10-06, num diretório temporário, `sha256sum -c --ignore-missing nuclei_3.11.1_checksums.txt` reportou `nuclei_3.11.1_linux_amd64.zip: OK`, e o `nuclei` extraído bateu com o pin `linux/amd64` do lock. Com `KP_TEMPLATE_SCAN_SKIP_BIN_PIN` unset e `KP_TEMPLATE_SCAN_NUCLEI_BIN` apontando para esse binário:

```bash
kp-template-scan 127.0.0.1 --nmap-output ports.txt
```

O `ports.txt` nomeava só `8765/tcp open`, um servidor HTTP Python preso a `127.0.0.1`. Exit 0. O stdout reportou um template carregado, um alvo, e um match de `kp-pinned-catalog-placeholder` em `http://127.0.0.1:8765/`. O `nuclei` que já estava no `PATH` ficou no lugar.

```bash
kp-template-scan 127.0.0.1 --nmap-output recon.txt
# tags intrusive/default-login/fuzz/dos: opt-in nomeado + segunda confirmação
kp-template-scan 127.0.0.1 --allow-intrusive-tags --confirmo-tags-intrusivas
# opcional: KP_TEMPLATE_SCAN_TSHARK_EXFIL=1 kp-template-scan 127.0.0.1 --nmap-output recon.txt
```

### Estágio 3 — CVE lookup (Go, `go/kp-cve-lookup/`)

API REST NVD 2.0 via `net/http` + JSON tipado (sem `curl`/`jq` no caminho de execução). **NVD**
corresponde faixas de versão via CPE. A ferramenta não adivinha semver.

```bash
kp-cve-lookup --product OpenSSH --version 9.6p1
kp-cve-lookup --product nginx --version 1.31.4
printf 'OpenSSH|9.6p1\nnginx|1.31.4\n' | kp-cve-lookup --batch
kp-cve-lookup --cpe23 'cpe:2.3:a:openbsd:openssh:9.6:p1:*:*:*:*:*:*'
kp-cve-lookup --keyword "obscure product"   # fallback: não filtrado por versão
```

`--json` numa consulta só devolve o JSON da NVD mais um array `kev` quando o HTTP é 200.
`--batch --json` devolve um envelope: `lookup_status` é `ok`, `partial` ou `failed`, e cada linha
repete esse status. `vulnerabilities` só aparece em linhas `ok` (array vazio ali é zero real).
Uma linha com falha omite o array. `--limit N` (env `ZERO_CVE_LIMIT`, padrão 20).

Cada CVE com consulta bem-sucedida traz um objeto `kev` (`in_kev`, `date_added`, `due_date`,
`ransomware`, `source`, `snapshot_version`, `snapshot_age_days`). O modo texto imprime uma linha
`KEV:`. O `kp-cve-lookup` lê `cisaExploitAdd` e `cisaActionDue` no mesmo registro CVE 2.0 da NVD
(`source` `nvd`). Ele não chama a CISA. Sem esses campos, lê o catálogo pinado
`data/kev/known_exploited_vulnerabilities.json` (`catalogVersion` **2026.10.02**, publicado em
**2026-10-02**, 1733 entradas, sha256 em `data/kev/PIN`) quando o arquivo é visível a partir do
diretório de trabalho ou do binário. `KP_KEV_SNAPSHOT` aponta outro arquivo e não confere o sha256
do pacote. A ferramenta nunca baixa o catálogo.

`in_kev` é `true`, `false` ou `"unknown"`. `false` significa que esse snapshot verificado omite a
CVE. Arquivo ausente, hash divergente ou JSON quebrado produz `"unknown"`, nunca `false`. Fora do
KEV não é não explorado. `due_date` é a data de ação da CISA no catálogo, não um prazo de todo
operador. `ransomware` vem do snapshot.

Cabeçalho opcional `NVD_API_KEY` (`apiKey`). Sem a chave, o limite público é 5 requisições / 30s
e o stderr avisa antes da primeira consulta; um batch de vários produtos pode receber HTTP 429.
Com chave, o limite é 50 requisições / 30s. **Nunca** faça commit da chave. A ausência da chave
sozinha não muda o exit.

Exit **0** quando toda consulta devolve HTTP 200. Exit **1** em erro de uso. Exit **3** quando
alguma consulta falha após as tentativas (`lookup_status` `failed` ou `partial` no stderr, e no
envelope JSON quando há `--json`). O modo texto não imprime “nenhum CVE encontrado” nessa falha.

Execução registrada em lab: OpenSSH 9.6p1 retornou CVEs incluindo **CVE-2024-6387** (RegreSSHion);
nginx 1.31.4 retornou **zero** com `lookup_status` `ok` — ausência é o achado.

### Estágio 4 — correlação (`kp-stage4`)

```bash
kp-stage4 --cve cve.txt --evidence path/to/cve.txt [--recon recon.txt] [--vuln vuln.txt]
```

O binário junta ids de CVE que já aparecem em `--cve`. Cada acerto é um objeto
`kp-finding.v1`, `candidate_state` `inconclusive`, validado contra
`schemas/kp-finding.v1.schema.json` antes de ir para o stdout. Um id que também
aparece em `--recon` ou `--vuln` é `stage4.cve-in-scan`. Um id só na consulta é
`stage4.cve-lookup-only`. Zero ids é `stage4.no-cve`: a ausência é o achado. O
binário não inventa id de CVE e não julga explorabilidade nem mitigação.

`--evidence` é o `location.path` do schema (relativo ao repo, sem `..`).
`--snapshot-sha` default é o SHA-256 do arquivo `--cve`.

O julgamento LLM / operador sobre esse achado continua em
`skills/security-recon/SKILL.md`. TUI: **`j`**. Não invente CVEs ou mitigações.

O handoff para `kp-striker` é opt-in. Quando o achado é `stage4.cve-in-scan`, o
stderr só nomeia o handoff e para. O portão exige as três condições:

1. a flag `--confirm-escalate` (a confirmação do operador);
2. um achado ancorado: um id de CVE presente na consulta **e** no texto de `--recon` ou `--vuln`;
3. um único `--target HOST`: não vazio, sem espaços, sem `-` no início.

Com a flag e sem alguma das outras condições, o `kp-stage4` sai 2 e não inicia o `kp-striker`.
Com as três, o binário grava a consulta, o texto do scan e os achados,
depois executa `kp-striker HOST --dast ARQUIVO` (`KP_STRIKER_BIN` troca o binário; absoluto e executável, ver §8).
O arquivo de ammo sai depois desse handoff, seja exit 0 do striker ou falha ao iniciar.
O Estágio 5 não roda por default.

> ⚠️ **O `kp-striker` chamado direto não tem portão.** As três condições acima só existem no
> caminho `kp-stage4 --confirm-escalate`. Use-o direto só em alvo autorizado.

### Estágio 4.5 — Validation Agent (obrigatório antes do Estágio 5 opt-in)

Layer C (Go, RE2, **zero LLM**, **nunca um veredito**):

```bash
kp-layer-c --target 127.0.0.1 [--fingerprint vuln.txt] stage4.json
```

Lê um envelope `security-finding` (arquivo ou stdin). JSON na saída: `pass` ou `flag` com
`MISSING_VERBATIM` / `TECH_MISMATCH` / `SCOPE_INVARIANT`. Exit 2 uso, 3 JSON inválido.

Layer A (FPC, somente harness — **não** bypass HTTP Ollama direto):

```bash
kp-layer-a --from-layer-c layer-c.json [--target HOST] [--model NAME] [--dry-run]
```

Antes do harness, Layer A lê a mesma sonda de inferência que `kp-health --json`.
`reachable: false` sai com **5** e não chama o harness. Quando ambos
`slots_busy` e `slots_total` são números e busy é pelo menos total, exit **5**.
`num_ctx_loaded: null` é aviso em stderr; o harness ainda roda.
Na TUI, a tecla `j` do Stage 4 imprime `reachable`, `slots_busy`/`slots_total` e
`num_ctx_loaded` no rodapé. Essa tecla não inicia nem encerra uma sessão de modelo.

Orquestrador:

```bash
kp-stage45 --findings stage4.json --target HOST [--fingerprint FILE] [--model NAME]
kp-stage45 --findings stage4.json --target HOST --layer-c-only
```

Argv do harness é montado apenas em `fpc/common/kpharnessinvoke.pas`:
`KP_HARNESS_CMD` (padrão `zero`) e `KP_HARNESS_EXEC_SUBCOMMAND` (padrão `exec`).
`KP_LAYER_A_HARNESS_EXTRA_ARGS` (opcional, separado por espaços) é anexado opacamente ao
`Extra` da Layer A após `-f` / `-m` — Layer A não valida esses tokens. Saída vazia do harness
falha uma checagem de forma (exit 4) — isso **não** é veredito de vulnerabilidade.

**Não** use `bin/kp-validate-phased` como Estágio 4.5: é avaliação por porta pelo harness (spike do desenho phased), não o contrato de julgamento da Layer A.

### Estágio 5 — pentest nativo (`kp-striker`, fase 1, keen-platypus#326)

O `kp-striker` é o Estágio 5 documentado. A fase 1 executa recon e correlação em um alvo
autorizado: ferramentas determinísticas `kp-*` primeiro, depois uma sessão ACP. Não chama
Strix, Docker nem Caido. A fase 1 não é um pentest concluído. Confirmação de ataque ao vivo,
passagem CLJ entre estágios e comparação de duas famílias de modelo seguem abertas.

> ⚠️ **O comando abaixo não tem portão:** não pede flag de confirmação nem achado ancorado. O
> portão fica no caminho `kp-stage4 --confirm-escalate` (Estágio 4). Só em alvo autorizado.

Rode depois dos Estágios 1–3 e do `kp-code-review`, e passe a saída deles como munição:

```bash
kp-striker TARGET --sast code-review-findings.txt --dast recon-vuln-scan-output.txt \
  --header "X-API-Key: ..." --max-turns 15
```

`man kp-striker` (`docs/man/kp-striker.1`, HONESTY OF STATE) registra o limite: uma execução
ao vivo fabricou um scan quando as ferramentas falharam. `groundedInTarget()` rejeita uma
resposta do harness que não nomeia o alvo. Essa checagem não prova o achado.

Legado, opt-in, não recomendado: `kp-deep-test` ainda envolve um binário local `strix`. Não é
o caminho do Estágio 5. Aposentadoria fica para depois.

### Publicar

Caminho canônico:

```bash
bin/kp-publish --findings envelope.json --name lab-127 --audience all --format all
```

`--audience dev|pmo|ciso|all`, `--format md|pdf|docx|jsonl|all`. `--comment-to pr|issue:OWNER/REPO#NUM`
publica um **resumo** via `gh` somente quando essa flag estiver definida. `--dry-run` exige `--comment-to`.
Exit 3 = falha de contrato do envelope (nada renderizado). Precisa de `pandoc` para vários formatos.

Export legado MD único (**bash**):

```bash
bin/kp-recon-export --target labhost --file report.md
bin/kp-recon-export-audience --target labhost --file report.md --format all
```

Diretório de saída padrão é um caminho de vault local a menos que `ZERO_RECON_OUT_DIR` /
`KP_RECON_AUDIENCE_OUT_DIR` esteja definido. Prefira `kp-publish` a menos que queira explicitamente o caminho
legado. PDF via `md2pdf-igeti` no caminho legado pode estar ausente.

---

## 4. Outros nativos despachados por Python

```bash
printf 'Authorization: Bearer secret\n' | kp-redact
# → Authorization: [REDACTED:auth]
```

`kp-redact` é o filtro fail-closed stdin→stdout usado por recon/vuln-scan (Go, `go/kp-redact/`).

```bash
kp-harness-setup                 # instala/atualiza cópias de skills do harness deste clone
kp-harness-setup --install-deps  # gerenciadores nativos de pacotes; TTY [s/N]; CI: --yes
kp-harness-setup --dry-run --json

zero-review                      # helper zero/tmux; skills não auto-instaladas (use kp-harness-setup ou KP_ZERO_REVIEW_ALLOW_SKILL_INSTALL=1 no cwd do repo)

KP_WEBHOOK_URLS='https://example.invalid/hook' kp-notify-webhook --stage 4 "correlation done"
# ou KP_WEBHOOK_URLS_FILE; timeout KP_WEBHOOK_TIMEOUT (padrão 15s)

OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 kp-otel --stage 1 -- kp-recon 127.0.0.1
OTEL_EXPORTER_OTLP_CERTIFICATE=/caminho/ca.pem OTEL_EXPORTER_OTLP_ENDPOINT=https://coletor.exemplo kp-otel --stage 1 -- true
```

`OTEL_EXPORTER_OTLP_CERTIFICATE` (padrão OpenTelemetry) adiciona um PEM de CA ao cliente HTTP OTLP
(só raízes webpki embutidas por padrão; `SSL_CERT_FILE` não é lido). PEM ausente ou inválido gera
aviso citando a variável; o comando embrulhado continua e preserva o exit. Falhas de export
distinguem status HTTP de erro TLS/conexão (sem texto enganoso `curl_ok`).

Webhook ou endpoint OTLP ausente é falha **barulhenta** (exit 3), não skip silencioso. Exit de `kp-otel` é sempre o comando encapsulado; falha de exportação só em stderr. Após qualquer edição em `skills/*/SKILL.md`,
execute `kp-harness-setup` para o store global do harness coincidir com o clone (#101/#102).
O `kp-harness-setup` usa `KP_HARNESS_CMD` (padrão `zero`). Ele instala as skills com `zero skills add`,
e o `--install-deps` só instala o `zero`; com qualquer outro harness cada skill é **`info`** (carregue-as
por esse harness) e um harness ausente falha com o nome dele. O `kp-health --install-missing` também
só instala o `zero` e nomeia qualquer outro harness ausente (keen-platypus#469).

### Provedores `zero` (não a escada de review do KP)

`zero-review` não inicia mais sessão. Ele aponta para `kp-review-phased` e sai com 2 (keen-platypus#390).

O `zero` suporta mais de um provedor, um ativo por vez:

- **Cloud:** ChatGPT (e similares) via OAuth (`zero providers use chatgpt`).
- **Local:** vários perfis blob Ollama, incluindo `granite-local` e `ik-llama-local` (ik_llama.cpp). Quando #217 (dev repo issues #217) foi aberta, o perfil local selecionado na estação do operador era `ik-llama-local`.

**Não há fallback automático** de um provedor `zero` para outro. Se o servidor local ativo não estiver escutando, o `zero` reporta JSON-RPC **-32603** (`upstream unreachable` / `connection refused`). Isso é condição esperada de lab, não defeito do Keen Platypus (#217). Troque o provedor você mesmo (`zero providers use <name>`) ou inicie o servidor local.

Isso difere de `kp-review-phased` com `--provider ladder` (padrão): percorre os perfis ordenados do harness em `KP_REVIEW_LADDER_PROFILES` (vazio = perfil ativo), uma chamada ao harness por pergunta, e avança ao próximo perfil quando uma chamada não consegue responder (#212); um `--provider <profile>` explícito é um único tier. Local vs externo vem do `baseUrl` do perfil; egress externo exige **`--allow-external-tier`** na CLI **ou** `KP_REVIEW_LADDER_ALLOW_EXTERNAL=1` (só API key não autoriza). O harness é conduzido via ACP por padrão (`KP_HARNESS_TRANSPORT=acp`, helper `go/kp-acp/`, modo `plan` porque o `kp-review-phased` pede); `KP_HARNESS_TRANSPORT=exec` seleciona `zero exec`. Substitua argv do agente ACP com `KP_HARNESS_ACP_CMD` (argv completo) ou `KP_ZERO_ACP_BIN` / `KP_HARNESS_CMD` mais `KP_HARNESS_ACP_SUBCOMMAND` (padrão `acp`). `kp-issue-triage` é o mesmo binário (assunto da issue, matriz `templates/kp-review-phased/issue.json`) e segue as mesmas regras; o texto da issue é dado não confiável, cercado no prompt, e o que sai para um perfil externo passa primeiro por `kp-redact` (fail closed). Entradas são checadas na porta: `--pr` e `--issue` devem ser inteiros positivos e `--repo` deve ser `OWNER/REPO` (letras, dígitos, `.`, `_`, `-`; o valor é concatenado em um caminho de API). Consulta `gh api .../pulls/N/files` que falha encerra a execução com exit 1 antes de qualquer chamada ao modelo, e um PR que remove um arquivo é fundamentado sem ele (#218, #221). Desenho: `docs/plans/PLAN_KP_PHASED_HARNESS_MATRIX.md` (índice de planos do mantenedor:
[README.pt_BR.md](README.pt_BR.md#planos-e-pmo-somente-em-inglês)).

**Modelo e tokens de cada chamada (keen-platypus#465):** o `calls[]` do `--json-out` e o log das chamadas dizem qual modelo respondeu, nunca o presumido, como `modelo: X (fonte: sessão|proxy|alias)`. A primeira fonte é o armazenamento de sessão do harness: depois de cada chamada, o KP lê só as linhas `provider_usage` que ela acrescentou (`resolvedModel` e tokens; as outras linhas têm o prompt e nunca são guardadas). O caminho é o ponto único **`KP_HARNESS_SESSION_EVENTS`**, com `{session}` (padrão `${XDG_DATA_HOME:-$HOME/.local/share}/zero/sessions/{session}/events.jsonl`; `off` desliga). Quando a sessão não resolve o modelo, a segunda fonte é o log do proxy FreeLLMAPI, só leitura e só colunas seguras, quando os três pontos **`KP_PROXY_REQUESTS_DB`** (caminho absoluto do banco do proxy), **`KP_PROXY_BASE_URL`** (o `baseUrl` do proxy) e **`KP_PROXY_CLIENT_UA`** (prefixo do user-agent do harness, por exemplo `zero/`) estão definidos e o `baseUrl` do perfil é o do proxy. O join é por user-agent e janela de tempo, com os tokens como desempate; na dúvida sai `ambiguous` e nenhum modelo é gravado. Limite conhecido: sem tokens de outra fonte, uma chamada concorrente do mesmo user-agent dentro da janela não é detectada, então rode uma revisão por vez contra o proxy. O banco do proxy é lido pela `libsqlite3.so.0` carregada em tempo de execução; sem ela o join sai `unavailable` e a revisão segue. Senão, só o alias (`alias não resolvido`). A tabela de famílias (`templates/kp-review-phased/model-families.json`) vem do KP instalado, nunca do checkout revisado. Ela é pré-requisito de toda execução que pode chamar um modelo (keen-platypus#475): ausente, ilegível ou inválida (`schema` diferente de 1, `families` vazia, família sem `id` ou sem nomes, `id` repetido ou `egress` diferente de `external`), o `kp-review-phased` (`--pr` e `--base`), o `kp-issue-triage` e o `kp-validate-phased` recusam antes de qualquer chamada, com saída 1, o motivo e o caminho procurado. A família `auto` (roteador, nome exato) é externa qualquer que seja o host: exige `--allow-external-tier` e prompt redigido (ADR-0019). Para apontar a segunda opinião para um perfil, copie a matriz, ponha `"profile"` na linha `second_opinion` (com `require_different_family: true`) e passe a cópia em `KP_REVIEW_MATRIX`; a regra de família continua valendo. Uma alegação confirmada por uma linha e refutada pela segunda opinião continua `refuted` (ADR-0015); as duas respostas, cada uma com o modelo e a fonte, ficam em `claims[].opinions`, no markdown e no comentário.

**Disjuntor, orçamento da rodada e sonda do tier 1 (keen-platypus#498):** toda chamada que falha recebe uma classe (`usage_limit`, `timeout`, `rate_limit`, `empty_answer`, `no_tools`, `harness_error`, `budget_exhausted`). `rate limit error: The usage limit has been reached` é permanente: o disjuntor do perfil abre na primeira e o perfil é pulado, sem chamada, no resto da rodada (`pulado (disjuntor aberto: <classe>)`). As outras classes abrem depois de **`KP_REVIEW_PHASED_BREAKER_N`** falhas seguidas da mesma classe (1..100, padrão 3); uma resposta zera a contagem. **`KP_REVIEW_PHASED_DEADLINE_S`** é o teto de quem chama, em segundos (1..604800, contado do início da rodada; ausente = sem orçamento), e **`KP_REVIEW_PHASED_BUDGET_PCT`** a parte dele que o LLM pode usar (1..100, padrão 80), contada a partir do fim do estágio 1 determinístico e nunca além do teto (keen-platypus#515). No `--pr`, o estágio 1 roda um `kp-code-review` por arquivo, até **`KP_REVIEW_PHASED_STAGE1_PARALLEL`** ao mesmo tempo (1..32, padrão `min(8, CPUs)`, `1` = em série), juntados na ordem dos arquivos; o teto o limita, e um estágio 1 cortado por ele termina a rodada `partial` (saída 0) sem o estágio 2. Com o estágio 1 completo, uma rodada em que toda chamada ao LLM falhou é `partial` com saída 0, e não `failed`. Com orçamento, cada chamada recebe no máximo o que resta dele; com menos de um segundo, nenhuma chamada é feita, a pergunta falha com `budget_exhausted`, e a rodada fecha com relatório e `- cobertura parcial:` em vez de morrer no timeout de quem chama. `--pr` e `--base` abrem o estágio 2 com uma chamada barata ao 1º perfil da escada (prompt `Responda só com a palavra OK.`), pelos mesmos portões, fora de `calls[]` e de todo contador; **`KP_REVIEW_PHASED_PROBE=0`** a desliga. Logo depois de `- **counters:**`, o relatório mostra, quando se aplicam: `- tier <perfil>: <c> chamada(s), <k> ok, <s>s[; disjuntor aberto (<classe>)]`, `- reserva usada: <perfis>`, `- orçamento: <d>s de <o>s (<pct>% de <teto>s)[; esgotado]` e `- cobertura parcial: <n> pergunta(s) sem resposta (<motivo>=<k>, ...)`. O `--baseline-report` ignora as linhas de tier e de orçamento. **`KP_REVIEW_PHASED_CALL_CAP_PCT`** (1..100, padrão 100 desde a keen-platypus#533; o 25 de antes era suposição sem medição e cortava modelos lentos como o hy3, de 100 a 200 s por pergunta) limita cada pergunta a um perfil externo a essa parte do orçamento, no mínimo 1 s, e **`KP_REVIEW_PHASED_PROBE_CAP_PCT`** (1..100, padrão 10) a sonda (keen-platypus#530). O teto só existe com orçamento e nunca para um perfil local (um modelo local frio mantém o timeout longo). Uma chamada cortada por ele é `timeout` para o disjuntor e registra `cortada pelo teto por chamada (<c>s)`; uma pergunta cortada é repetida uma vez no mesmo perfil, numa sessão nova e antes do próximo tier, quando ainda resta um teto inteiro no orçamento (`; nova tentativa no mesmo perfil (2 de 2)`); a sonda nunca é repetida e nunca há uma 3ª tentativa. Sem resposta, a pergunta fica `call_capped`, que põe `budget_exhausted` em `outcome.reasons`. `100`, o padrão, é o comportamento de antes do teto. Numa rodada com corte, a linha `- teto por chamada: <k> chamada(s) cortada(s), <r> repetida(s) (perfil externo <c>s, sonda <p>s)` vem logo depois de `- orçamento:`, e o `--baseline-report` também a ignora. `KP_REVIEW_PHASED_MAX_OUTPUT_BYTES` (65536..67108864, padrão 8388608) é o teto do stdout e do stderr de cada filho do harness na pool (keen-platypus#533): passou dele, o filho é morto, a saída é descartada sem leitura e a chamada falha como `harness_error` (`saída do harness passou de <teto> bytes`), sem nova tentativa no mesmo perfil; a escada vai para o próximo tier.

**Sinais, resultado e inconclusivo crônico (keen-platypus#499):** o relatório do `--json-out` traz `signals[]` (toda alegação, alegação cortada e achado classificado de scanner, com o estado em que ficou), `unanswered[]` e `outcome` (conclusivo ou não, com os motivos enumerados); veja `docs/PHASED_REVIEW_REPORT_SCHEMA.pt_BR.md`. Cada rodada acrescenta uma linha (`v`, `at`, `mode`, `repo`, `conclusive`, `reason`; nada mais) a **`KP_REVIEW_PHASED_HISTORY`** (padrão `${XDG_STATE_HOME:-$HOME/.local/state}/kp/review-phased-history.jsonl`; `off` desliga). Quando as últimas **`KP_REVIEW_PHASED_CHRONIC_N`** rodadas (2..50, padrão 3) foram não conclusivas pelo mesmo motivo, o stdout diz `- autodiagnóstico: inconclusivo crônico: <reason> nas últimas <N> rodadas; causa provável: <dica>`. Ele só informa: nada roda de novo e o código de saída não muda.
As rodadas fechadas pelo tier-0 (`llm_not_run`) ficam no histórico mas nunca contam para ele, e fora de UNIX o histórico fica desligado em silêncio, como com `off` (keen-platypus#503).

**Log por execução, recusas e tier-0 opcional (keen-platypus#504):** `--log-dir DIR` (um diretório de verdade que já existe) grava `DIR/kp-review-phased-<UTC>-p<pid>.jsonl`, uma linha JSON por chamada de ferramenta ou de modelo assim que ela termina e uma linha final `outcome`, só com enums, números e uma lista permitida de cada comando (nunca stdin, saída, texto de erro, ambiente ou prompt); um `--log-dir` inutilizável sai 2. Toda saída diferente de 0 antes de o outcome ser calculado termina o stdout com `kp-review-phased: refused reason=<reason>[ arg=<opção>]` (por exemplo `usage_error`, `ref_mismatch` quando o checkout não é o head da PR, `stage1_failed`, `tier0_required`), com o mesmo código de saída e sem `--json-out`. O tier-0 (Remora) ausente ou sem licença é um caso normal: o `outcome.tier0` e a linha `- tier-0: <state>[ (<cause>)]` do stdout dizem isso, e a rodada é a mesma que com o tier-0 escalando. Veja `docs/PHASED_REVIEW_REPORT_SCHEMA.pt_BR.md`.

**Modo pre-PR local (`--base REF`):** depois do `kp-code-review` determinístico e do tier-0 CLJ opcional
(Sage Remora), o KP executa a mesma escada do harness que `--pr` com
`templates/kp-review-phased/base.json` (candidates por arquivo alterado, validate/refute por claim). O
relatório lista claims e vereditos; se nenhum tier responde uma linha, o relatório diz **sem veredito**
e a saída é **1** (nunca “limpo”). Falhas do tier-0 usam vocabulário fechado (ausência de
`KP_SAGE_REMORA_DIR`, `clojure`, licença, timeout, linha de saída do Remora ou JSON sem `decisions[]`).
O `kp-health` ganha o grupo info **tier-0 (CLJ/Remora)** com dicas de configuração.

**Cenário — review phased de PR (somente perfis locais, grounding a seco):**

```bash
export KP_HARNESS_CMD=zero
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder
# Exit 0: relatório markdown final em stdout (progresso em stderr); exit 1 se gh .../pulls/N/files falhar antes de qualquer chamada LLM ou a execução terminar em falha.
```

**Cenário — relatório legível por máquina + comentário opt-in no PR (achado faseado):**

```bash
kp-review-phased --pr 252 --repo DataBoar/keen-platypus --provider ladder \
  --json-out /tmp/kp-phased-report.json
kp-code-review-pr-comment --from-report /tmp/kp-phased-report.json --finding claim-1 --dry-run
# Imprime TARGET: owner/repo#PR path:line e BODY: …; use --summary em vez de --finding para o resumo.
# Sem --dry-run publica via gh (repo/PR/head_sha sempre do JSON do relatório).
```

**Cenário — triagem de uma issue pelo harness:**

```bash
kp-issue-triage --issue 258 --repo DataBoar/keen-platypus
# Mesmo binário que kp-review-phased; corpo da issue não confiável é cercado; tier externo precisa de --allow-external-tier.
```

**Cenário — julgar uma linha de achado de recon (tecla `j` da TUI usa esta forma):**

```bash
kp-validate-phased lab.example --finding "22/tcp open ssh OpenSSH 9.6p1" --answer-only
# Imprime resposta do harness em stdout; diferente de zero se harness inacessível ou transport mal configurado.
```

**Cenário — perfil cloud externo (flag de consentimento explícita):**

```bash
kp-review-phased --pr 1 --repo OWNER/REPO --provider some-cloud-profile --allow-external-tier
# Ou: KP_REVIEW_LADDER_ALLOW_EXTERNAL=1 kp-review-phased ... --provider ladder
```

O KP não tem mais cliente HTTP de modelo próprio. `kp-review-phased`, `kp-issue-triage`, `kp-validate-phased`, `kp-review` e os juízes da TUI (tecla `j` em um achado ou em um caminho revisado, que executam `kp-validate-phased <target> --finding <line> --answer-only` e `kp-review <path>`) passam todos pelo harness; `tests/bats/kp_no_direct_llm_http.bats` falha em qualquer nova chamada direta. O controle de raciocínio é o campo `effort` de uma linha da matriz e só funciona quando o harness e o modelo o respeitam. Nota de modelo (registrada na thread #212 (dev repo issues #212)): `lfm2.5:latest` é modelo thinking que ignora `think:false` e `reasoning_effort:"none"` e vaza `<think>` bruto em `content`; `qwen3.5:9b` respeita `reasoning_effort` `none`.

`kp-review` é a escada faseada. Um path solto, que antes era um prompt único, é recusado (keen-platypus#390). A checagem de resposta degenerada (`sem veredito`, `empty`, `markers`, `low_unique_ratio`, `no_target_ref`) continua na unidade de review e é coberta por `TTestKpReview`.

---

## 5. Sem bash restante no pipeline principal

Estágios 1–3 mais os wrappers em cutover acima são shims Python sobre nativos compilados. **Não** há
ferramenta bash restante no pipeline principal de security-recon (Estágio 3 `kp-cve-lookup` foi
o último; agora Go).

Signal é **opt-in**. Env ausente → exit 3, não entrega falsa.

---

## 6. Exemplo de saída mecânica (forma, não scan ao vivo)

Alvo inválido (Go `kp-recon` via shim) escreve em stderr, por exemplo:

```text
kp-recon: REJEITADO — "10.0.0.0/24" contém vírgula/asterisco/barra/espaço (padrão de múltiplos alvos ou CIDR)
```

(Se o binário nativo nunca foi compilado, o shim imprime que o binário nativo não foi encontrado
— [TROUBLESHOOTING.md](TROUBLESHOOTING.md).)

Cabeçalho do Estágio 1 (caminho de sucesso):

```text
kp-recon: alvo validado = 127.0.0.1 (único, sem CIDR/wildcard/lista)
=== kp-recon (blue-team): 127.0.0.1 ===
kp-recon: RDAP omitido (alvo loopback/privado — registro público não aplica)
… nmap -sV --open output, redacted …
=== kp-recon: fim (alvo único: 127.0.0.1) ===
```

Lookup por produto do Estágio 3 imprime ids/severidades CVE da NVD ou linha explícita “no CVE found”. Não
trate página vazia silenciosa como sucesso sem ler essa saída.

---

## 7. Bestiário — o que é real vs planejado

### Sage triage (FPC; pipx `kp-sage-triage`)

`bin/kp-sage-triage` lê um JSON de achado em **stdin** e imprime JSON
(`triage_source` `embedded` ou `sage-real`, `recommend_deep_test`, `summary`). A TUI chama com
timeout curto; a linha é **consultiva**. **`S`** ainda confirma o `kp-deep-test` legado.

| Env                        | Papel                                                                   |
| ---                        | ----                                                                    |
| `KP_SAGE_ENDPOINT`         | Identificador/URL do endpoint Sage. Vazio = Sage desligado.             |
| `KP_SAGE_LICENSE_JWT_FILE` | Caminho para arquivo `.lic`. Vazio ou arquivo ausente = Sage desligado. |
| `KP_SAGE_BIN`              | Binário Sage (padrão `sage`)                                            |
| `KP_SAGE_TIMEOUT`          | Segundos (padrão **10**)                                                |

`kp-license-check` verifica um grant JWT contra a âncora embutida Ed25519+ML-DSA. `-require-grant keen-platypus` aceita só o valor `licensed`. Binário de release recusa `-ed25519-pub`, `-mldsa-pub` e `KP_LICENSE_TEST_PUBKEY_OVERRIDE`, e ignora `KP_LICENSE_CHECK_BIN`. `KP_SAGE_REMORA_DIR` continua nomeando o checkout do sage-remora. O gancho ignorado existe só em build com `-tags licensetest` ou `-dKP_LICENSE_TEST_OVERRIDE`. `-h` diz o mesmo. O pré-voo é conveniência. O gate é o serviço.

Tanto endpoint **quanto** arquivo de licença legível são obrigatórios antes de tentar Sage. O KP executa o pré-voo `kp-license-check` primeiro (âncora híbrida embutida e grant `keen-platypus`). Depois passa apenas o caminho JWT (`SAGE_LICENSE_JWT_FILE`, e só quando o caller não definiu) e nunca uma chave pública. Sage Remora verifica esse token com sua própria âncora embutida (sage-remora#74); `SAGE_LICENSE_ED25519_PUB` e `SAGE_LICENSE_MLDSA_PUB` não são definidos, sobrescritos ou removidos pelo KP. Timeout, binário ausente ou
exit Sage diferente de zero → fallback **embedded** (`triage_label` menciona Sage indisponível). Sem env
→ embedded com “Sage not configured”, e o binário Sage **não** é invocado.
O padrão de 10 segundos foi fixado em 2026-10-06 a partir de cinco execuções frias de
`clojure -M:run --persona code-review` depois que o sage-remora `83a21a8` liberou o pool de
agents (1,097, 1,087, 1,458, 1,759 e 2,576 s; máximo 2,576 s). É o menor múltiplo de 10 que
é pelo menos o dobro desse máximo. Timeout escala para o LLM e não aprova.

```bash
kp-license-check -token "$HOME/.config/databoar/license.jwt" -require-grant keen-platypus -json
# Exit 0 → grant OK; build release recusa -ed25519-pub / -mldsa-pub fornecidos pelo caller (veja --help).
```

```bash
printf '%s' '{"finding_id":"KP-001","level":"error","message":"…","cve_id":"CVE-2024-6387"}' \
  | kp-sage-triage
```

Isso **é** uma entrada pipx após #169 (`kp-sage-triage`). Ferret não é esta ferramenta.

Os gêmeos Clojure Sage/Remora não são as skills/wrappers adversariais (postura tipo Strix); a
diferença e a ordem de escalonamento estão em
`docs/plans/PLAN_KP_CLJ_TWINS_VS_ADVERSARIAL_WRAPPERS.md` (ver [índice de documentação](README.pt_BR.md#planos-e-pmo-somente-em-inglês)).

### Faithful Ferret — planejado

`docs/plans/DECISION_51-ferret-stage4-confirmation.md` / #150 (dev repo issues #150):
confirmação determinística de **fatos** CVE/versão após enumeração. **Nenhum** dispatch KP ou
env de operador documentado como live. Não configure um JWT Ferret aqui e espere que o Estágio 4 o chame.

### Latent Lynx (`kp-lynx-query`, FPC)

Índice + KNN sobre relatórios KP passados (#151 (dev repo issues #151) /
#169 (dev repo issues #169)). Fail-graceful: stdout é sempre
JSON; `pwsh` / `latent-lynx` ausentes produzem `{"available":false,"reason":"…","hits":[]}` com
exit 0.

```bash
kp-lynx-query --query "OpenSSH CVE" [--top-k 5] [--reindex]
```

O `kp-lynx-query` e a indexação no fim da rodada do `kp-striker` leem as mesmas duas variáveis:

| Variável            | Valores                                                                                                       |
| ---                 | ---                                                                                                           |
| `KP_LYNX_EMBEDDER`  | `mock` (padrão): determinístico, **não semântico**. `candle`: semântico, modelo real. Outro valor: erro       |
| `KP_LYNX_MODEL_DIR` | Diretório local do modelo. Obrigatório com `candle`; nunca é baixado. Ignorado com `mock`                     |

O KP sempre passa `--embedder` ao `latent-lynx`, cujo padrão próprio é `candle` desde a 0.1.0.
O `candle` também exige um `latent-lynx` compilado com `--features candle`. Com `mock`, o stderr
diz que a busca não é semântica, e o JSON do `kp-lynx-query` (`"semantic": false`) e o resumo do
`kp-striker` também. Configuração inválida é erro antes de o `latent-lynx` rodar e não apaga o
índice existente.

O índice guarda o embedder que o gravou, e o `latent-lynx` recusa mistura. Depois de trocar o
`KP_LYNX_EMBEDDER`, rode `kp-lynx-query --reindex`; para o `kp-striker`, aponte o
`KP_STRIKER_LYNX_DB` para um arquivo novo.

No `kp-striker` a indexação é best-effort: a falha não muda o código de saída, mas vai ao stderr e
ao resumo como `[lynx] NÃO INDEXADO`.

## 8. Mudanças de comportamento

Três mudanças fail-closed. Nas duas primeiras, valor ausente ou relativo é erro.

### `kp-publish` e `KP_PUBLISH_REPO_ALLOWLIST`

O `kp-publish` posta um comentário com `gh` só por `kpgit.TrustedTool`. Um `gh` achado dentro do diretório de trabalho não é executado.

`KP_PUBLISH_REPO_ALLOWLIST` é uma lista separada por vírgulas de `OWNER/REPO`. Espaços em volta de cada nome são ignorados. O destino precisa ser igual a um nome.

Valor vazio, valor só com espaços, ou variável ausente recusa todo destino. O comentário não é postado. Para permitir um repositório:

```bash
export KP_PUBLISH_REPO_ALLOWLIST='DataBoar/keen-platypus'
```

Vários nomes:

```bash
export KP_PUBLISH_REPO_ALLOWLIST='DataBoar/keen-platypus,DataBoar/other'
```

Um destino fora da lista é recusado. O erro nomeia o repositório, não o corpo do comentário.

### `kp-striker` e `KP_REPO_ROOT`

`installRoot()` aceita `KP_REPO_ROOT` só quando o valor é um caminho absoluto. Valor vazio, valor só com espaços e valor relativo são erro. A raiz da instalação não é derivada do diretório atual.

Com a variável absoluta, o harness usa esse diretório. Vazia ou relativa, um `bin/` do checkout não entra no `PATH`.

O `kp-striker` só roda com uma configuração de instalação válida. Com `KP_REPO_ROOT` ausente, vazio, só com espaços ou relativo, ele sai com código 2 e escreve o motivo no stderr. Isso acontece antes de criar diretório temporário, iniciar captura ou executar qualquer binário. O `KP_ACP_BIN` é opcional, mas, quando definido, precisa ser um caminho absoluto. Valor relativo ou nome simples, como `kp-acp`, também sai com 2.

Isso quebra um hábito antigo. Rodar o `kp-striker` de dentro do checkout sem `KP_REPO_ROOT` funcionava por acidente, porque `go/kp-acp/kp-acp` e `bin/kp-*` eram resolvidos a partir do diretório atual. O mesmo vale para o `kp-stage4 --confirm-escalate`, que passa o ambiente dele ao `kp-striker`. Exporte `KP_REPO_ROOT` antes de rodar qualquer um dos dois.

A mesma regra vale para os outros dois executáveis que o `kp-striker` recebe pelo ambiente, `KP_OTEL_BIN` e `LYNX_BIN`: ausentes, ou com caminho absoluto. Valor relativo sai com 2, mesmo com `KP_RUN_NO_OTEL=1`, e o binário que ele nomeia nunca roda.

```bash
export KP_REPO_ROOT='/caminho/absoluto/do/checkout/keen-platypus'
```

### Variáveis que nomeiam um executável

Cada variável abaixo fica ausente ou traz o caminho absoluto de um arquivo executável. Valor relativo
ou nome simples era resolvido a partir do diretório atual, que pode ser um checkout hostil. Agora é
erro: saída 2, motivo no stderr, e nada roda. Não há troca por outro binário
([ADR-0025](adr/ADR-0025-helper-binaries-absolute-or-path.md)).

| Variável                      | Quem lê                                | Valor relativo      | Absoluto, mas ausente ou não executável                                                                      |
| ---                           | ---                                    | ---                 | ---                                                                                                          |
| `KP_NATIVE_BIN`               | dispatcher Python (`bin/kp-*`)         | saída 2             | saída 2                                                                                                      |
| `KP_OTEL_BIN`                 | dispatcher Python e `kp-striker`       | saída 2             | dispatcher: saída 2. `kp-striker`: aviso no stderr, e roda sem telemetria                                    |
| `KP_STRIKER_BIN`              | `kp-stage4 --confirm-escalate`         | saída 2             | saída 2, e o `kp-striker` não é iniciado                                                                     |
| `KP_TEMPLATE_SCAN_NUCLEI_BIN` | `kp-template-scan`                     | saída 2             | saída 2                                                                                                      |

- `KP_RUN_NO_OTEL=1` não libera um `KP_OTEL_BIN` relativo. O dispatcher então só deixa de conferir se
  o arquivo é executável.
- Uma instalação pipx que traz o binário nativo usa esse binário e não lê o `KP_NATIVE_BIN`.
