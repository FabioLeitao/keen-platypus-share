# Recibo de run e achado de code-security (v1)

**English:** [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)

Esta página descreve os contratos JSON aplicados por `schemas/kp-run-receipt.v1.schema.json`,
`schemas/kp-finding.v1.schema.json` e pela biblioteca Go `go/kpreceipt`. O validador Go é
**normativo** e deve ser **pelo menos tão rigoroso** quanto o JSON Schema nas regras estruturais
(campos desconhecidos, obrigatórios, enums, limites) além das regras semânticas abaixo (consumidores
só com schema não veem códigos explícitos como `ErrNewerMinor`). Valide um arquivo com
`kp-receipt-validate <arquivo|->` (veja `kp-receipt-validate(1)`).

## Decodificação estrita

Antes das checagens semânticas, `go/kpreceipt` aplica regras JSON fail-closed que um validador só de
schema pode não cobrir:

- **Chaves duplicadas** em qualquer profundidade de objeto são rejeitadas (o comportamento
  last-wins padrão do `encoding/json` não é usado para recibos de segurança). Chaves que diferem só
  por maiúsculas/minúsculas contam como duplicatas.
- **Chaves com distinção de maiúsculas**: cada chave de objeto deve coincidir exatamente com a
  grafia do schema (por exemplo `findings`, não `Findings`); chaves com caixa errada são rejeitadas
  mesmo quando o `encoding/json` as aceitaria.
- **Dados após** o primeiro valor JSON de nível superior são rejeitados; espaço em branco no final é
  permitido.
- **Chaves obrigatórias** devem estar presentes e não nulas onde o schema declara `required` (inclui
  `findings`, que deve ser um array JSON e pode ser vazio).
- **`schema_version`** deve seguir a gramática canônica
  `^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*))?$` (sem sinal, sem espaços ao redor, sem zeros à esquerda como
  `01` ou `1.00`).

## Higiene de texto

Muitas strings do recibo vêm do **repositório analisado** (caminhos, ids de regra, severidades) e
aparecem em comentários de PR, terminais e chaves de dedupe. O `go/kpreceipt` classifica cada campo
string e rejeita caracteres de Trojan Source / escape antes da validação semântica:

| Classe | Campos (exemplos) | Regras |
| --- | --- | --- |
| **Identificador** | `repo`, `mission`, `scope`, `tools[].name`, `rule_id`, `tool_severity`, metadados de egress/model/harness, `signal_ids`, digests, timestamps | Somente ASCII imprimível (`U+0020`–`U+007E`; versões de ferramenta podem ter espaços). Rejeita **Cf/Co/Cs/Zl/Zp**, caracteres de tag (`U+E0000`–`U+E007F`), seletores de variação (`U+FE00`–`U+FE0F`, `U+E0100`–`U+E01EF`), controles, bidi e `U+2028`/`U+2029`. Homóglifos e outros caracteres confundíveis **não** são detectados (fora do escopo). |
| **Caminho repo-relativo** | `findings[].location.path` | Sem invisíveis (mesmo conjunto acima). Letras e símbolos não ASCII permitidos (por exemplo `docs/ção/arquivo.go`). Segmentos canônicos: sem `//`, `.`, `/` final, `/` inicial, barra invertida, unidade ou `..`. |
| **Caminho de ferramenta** | `tools[].path` | Mesma rejeição de invisíveis; caminho **absoluto** (`isAbsoluteToolPath`: POSIX, unidade Windows ou UNC). Sem `..`; deve nomear um arquivo (não `/`, `C:\` ou `\\host\share` sozinhos); sem `/` ou `\` final. |
| **Texto livre** | *(nenhum nos structs de recibo/achado v1 hoje)* | Se surgir no futuro: só `\n` e `\t` entre controles; demais controles e marcas bidi são rejeitados. |

`tools[].name` e `findings[].tool` também seguem a gramática `[a-z0-9][a-z0-9._-]*` (ids de adapter em
minúsculas; nomes duplicados após normalização de caixa são rejeitados).

## Regras que só o validador Go impõe

Validadores JSON Schema de terceiros são úteis, mas **não equivalem** a `kp-receipt-validate` /
`go/kpreceipt.ParseRunReceipt`. O validador Go exige ainda:

| Regra | Notas |
| --- | --- |
| Decodificação JSON estrita | Chaves duplicadas, dados após o JSON, chaves obrigatórias não nulas (acima). |
| Higiene de texto | Rejeição de controle/bidi e segmentos de caminho canônicos (acima). |
| `location.snapshot_sha` | Deve ser igual a `base_sha` ou `head_sha`. |
| `timings` | RFC3339 UTC com sufixo `Z`; `finished_at` ≥ `started_at`. |
| `tools[].path` | Quando presente, deve ser **absoluto** (POSIX `/…`, unidade Windows ou UNC). |
| Achados vs cobertura | Achado só pode referenciar ferramenta com `coverage: completed`; ferramentas `failed` nunca geram achado. |
| Gates de versão | Campos opcionais (`harness`, `tools[].digest`, `tools[].signal_ids`, …) rejeitados abaixo do minor que os introduziu. |
| Semântica de veredito | `Verdict()` / regras de inventário incompleto (abaixo). |

## `schema_version` e compatibilidade do validador

- `"1"` e `"1.0"` são equivalentes. Validadores anunciam o **minor** máximo aceito
  (`go/kpreceipt.ReceiptSupportedMinor`).
- A grafia deve obedecer à gramática canônica acima (por exemplo `+1`, ` 1` e `01` são rejeitados).
- Mesmo major, minor do recibo **≤** minor suportado: valida (campos desconhecidos nessa versão ainda são
  **rejeitados** — fail-closed).
- Mesmo major, minor do recibo **>** suportado: `kp-receipt-validate` imprime `newer_minor` no stderr e sai com
  **3** (`ErrNewerMinor` em Go).
- Major diferente: `unsupported_major` no stderr, saída **3** (`ErrUnsupportedMajor`).
- Outra entrada inválida: saída **1**.

## Recibo de run (campos obrigatórios)

| Campo | Significado |
| --- | --- |
| `schema_version` | `MAJOR` ou `MAJOR.MINOR` canônico (`"1"` significa `1.0`). |
| `repo`, `mission` | Identificador do repositório e da missão. |
| `base_sha`, `head_sha` | Refs imutáveis do snapshot (hex minúsculo, 40 ou 64 caracteres). |
| `scope` | Etiqueta não vazia do que foi analisado (por exemplo `diff`). |
| `tools[]` | Por ferramenta: nome, versão, `path` **absoluto** opcional e `coverage` (abaixo). |
| `egress` | Estado de política e metadados do provedor — nunca conteúdo do payload. |
| `instructions_digest` | Digest SHA-256 hex do pacote de instruções usado. |
| `timings` | `started_at`, `finished_at` (RFC3339 UTC com sufixo `Z`), `duration_ms` opcional ≥ 0; `finished_at` ≥ `started_at`. |
| `findings[]` | Achados normalizados (pode ser vazio). |

Campos de texto livre têm limite no schema e em `go/kpreceipt` (por exemplo `repo` ≤ 512, `mission` ≤ 64,
`tools[].name` ≤ 128, `location.path` do achado ≤ 4096).

### Campos opcionais v1.0 (somente contagens/digests)

| Campo | Significado |
| --- | --- |
| `model` | `requested` e `effective` quando o modelo efetivo difere do pedido. |
| `usage` | Contagens de tokens: `input`, `output`, `cached` (cada ≥ 0 quando presente). |
| `claims_dropped` | `count` (≥ 0) e `reasons_digest` quando claims foram descartadas. |

### Campos opcionais v1.1 de identidade (`schema_version` ≥ `1.1`)

| Campo | Significado |
| --- | --- |
| `tools[].digest` | SHA-256 hex do binário **executado** do adaptador (host), não do projeto. |
| `harness` | `{name, version, mode, profile}` — strings limitadas que identificam o harness. |

Use `schema_version` `1.1` (ou minor superior ainda suportado) com esses campos. Em `1.0`,
`kp-receipt-validate` rejeita `harness` e `tools[].digest` mesmo que validadores mais novos conheçam as chaves.

### Campos opcionais v1.2 (`schema_version` ≥ `1.2`)

| Campo | Significado |
| --- | --- |
| `tools[].signal_ids` | Ids de sinal do inventário que motivaram o adaptador (strings limitadas; rastreabilidade do plano #232). |
| `inventory_digest` | SHA-256 hex de **tree + signals** do `kp-inventory` (`digest_tree_signals`); independente do host. |
| `inventory_truncated` | `true` quando o walk do inventário atingiu limites provisórios (`tree.scan.truncated`). **`Verdict()` é `incomplete`** enquanto for true (cobertura parcial; sem truncamento silencioso). |

Use `schema_version` `1.2` com `signal_ids`, `inventory_digest` ou `inventory_truncated`. Em `1.0` / `1.1`, `kp-receipt-validate` rejeita
`tools[].signal_ids` não vazio.

### Valor de cobertura `not_configured` (`schema_version` ≥ `1.6`)

`tools[].coverage` pode ser `not_configured` só quando o minor do recibo é pelo menos 6. Um recibo em
`1.5` ou menor com esse valor é inválido (`tools[i].coverage not_configured requires schema_version >= 1.6`).
O valor significa que a ferramenta não rodou porque o operador não forneceu um bundle de regras verificado.
Não é `failed`, não gera achado, e `Verdict()` continua `incomplete`. Emita `1.6` só quando alguma
ferramenta usa esse valor. Caso contrário, mantenha o minor menor que o resto do recibo exige
(`1.5` quando há `run_id` e nenhuma ferramenta está `not_configured`). Um recibo `1.6` inclui `run_id`: todo minor a partir de 5 exige esse campo.

### Hit histórico do gitleaks (`schema_version` ≥ `1.7`)

`findings[].commit` é o SHA completo do commit (40 ou 64 hex minúsculos) de um hit `git` do gitleaks.
`findings[].exists_at_head` é booleano. Os dois aparecem juntos, e só quando há `commit`.
Um hit da árvore de trabalho omite os dois. O commit curto nos relatórios é um prefixo de 12 caracteres
de `commit`, não um segundo campo gravado. `location.snapshot_sha` continua sendo o HEAD varrido.

`exists_at_head` registra se `location.path` existe nesse HEAD varrido (`git cat-file -e` via `kpgit`,
um único argumento `sha:path`). **`history only` não significa que o segredo está seguro.** Um segredo
removido do HEAD continua exposto no histórico do git e exige rotação. A flag não diz que o segredo
ainda está naquela linha.

Um recibo em `1.6` ou menor que preencha qualquer um dos campos é inválido. Um recibo `1.6` que omita
os dois continua válido. Emita `1.7` só quando algum achado traz esses campos. `run_id` é preenchido
sempre que o mínimo exigido pelo conteúdo é pelo menos `1.5`.

### Motivo do truncamento do inventário (`schema_version` ≥ `1.8`)

`inventory_truncation` aparece só quando `inventory_truncated` é true. Registra `reasons`
(`file_bytes`, `file_count`, ou os dois) e os tetos que dispararam (`max_file_bytes`, `max_files`).
`file_bytes` significa que um arquivo regular passou do teto de leitura e a varredura continuou.
`file_count` significa que a varredura parou no teto de arquivos. `Verdict()` continua `incomplete`.
`kp-code-security` repete o mesmo motivo em stderr. Um recibo em `1.7` ou menor que inclua o objeto
é inválido. Um recibo `1.7` que só define `inventory_truncated` continua válido. Emita `1.8` só
quando o objeto está presente.

### Motivo do candidato (`schema_version` ≥ `1.9`)

`findings[].candidate_reason` registra por que `--validate-candidates` descartou um achado ou o
deixou `inconclusive`. O texto é ASCII imprimível e não inclui a linha casada nem um segredo.
`dismissed` permanece no recibo e fora de `ActiveFindings()`. Um recibo em `1.8` ou menor que
preencha o campo é inválido. Um achado `dismissed` que omite o campo continua válido. Emita `1.9`
só quando algum achado traz o campo. `confirmed` continua exigindo confirmação `deterministic` ou
`human`. Confirmação só de LLM não confirma um achado.

Consumidores internos de `ReceiptSupportedMinor` / `ParseRunReceipt` aceitam `1.9` com este bump:
`go/kpreceipt`, `go/kp-receipt-validate`, `kp-code-security` (run e report) e `go/kpreport`.
`kp-sage-triage`, a TUI e `kp-lynx-query` não interpretam `kp-run-receipt`. O relatório de revisão
em fases é outro schema. Esses chamadores não precisam de rollout extra.

### Reservados para uma versão menor futura (ainda não em v1.0 / v1.1)

Não emitir até um minor futuro documentar:

| Campo planejado | Notas |
| --- | --- |
| **Registro de egress por chamada** (#240) | `{provider, model pedido/efetivo, tier, origem do consentimento (flag\|env), SHA-256 do payload, contagem de bytes}` — só metadados. |
| **context_pressure** (C10.2) | Gancho do plano para sinais de orçamento de contexto. |
| **custo estimado** | Inteiro em micro-USD ou string decimal — nunca float JSON. |
| **recibo de decisão humana** (C11.8) | Resultado HITL estruturado, separado dos achados. |

## Estados de cobertura (`tools[].coverage`)

| Estado | Significado |
| --- | --- |
| `not_applicable` | O inventário não tem nada para esta ferramenta analisar. |
| `not_installed` | Aplicável, mas a ferramenta está ausente (nunca auto-instalada). |
| `not_authorized` | Bloqueada por política ou falta de consentimento. |
| `failed` | Executou e falhou — nunca gera achado nem implica “limpo”. |
| `not_configured` | Aplicável, mas o operador não forneceu um bundle de regras verificado (`schema_version` ≥ `1.6`). Não é falha da ferramenta e nunca é achado. Complete a cobertura do semgrep com `kp-code-security --offline-bundle` (bundle do operador; `MANIFEST.sha256` é verificado). Regras que vêm no repositório alvo não são caminho equivalente: só são confiáveis quando o operador confia nesse repositório. Um repositório hostil pode trazer regras vazias e parecer completo. |
| `completed` | Concluiu; resultados válidos para o escopo da ferramenta. |

`tools[].version` é obrigatória quando a cobertura é `completed` ou `failed` (a ferramenta rodou). Pode ficar
vazia para `not_installed`, `not_authorized`, `not_applicable` ou `not_configured`.

### Linhas de cobertura sem adaptador

O `kp-code-security` acrescenta estas linhas em `tools[]` a partir do inventário. Elas usam só campos
que já existem (`coverage_reason` e `module`, `schema_version` ≥ `1.4`), então não há minor novo.

| Linha | Cobertura | Significado |
| --- | --- | --- |
| `kp-base-image-eol` | `not_run` | Um `FROM` de Dockerfile usa imagem base fora de suporte. O `coverage_reason` começa com `advisory data may be incomplete: base image EOL`. **`Verdict()` é `incomplete`, nunca `clean`** (#443). |
| `kp-base-image-eol` | `not_applicable` | Nenhuma imagem EOL foi achada, mas alguma não pôde ser avaliada, ou a tabela de EOL está vencida. O motivo diz qual. O veredito não muda. |
| `kp-language-coverage` | `not_applicable` | Há arquivos-fonte das linguagens listadas, vistos pela extensão, sem sinal no inventário (#442). O veredito não muda. |

O `tools[].version` de `kp-base-image-eol` é o dia da última conferência da tabela de EOL. Sem nada a
declarar, nenhuma linha é escrita. `report.md` e `report.sarif` repetem cada linha em inglês e pt-BR.
Regras e limites: [CODE_SECURITY_KNOWN_LIMITS.pt_BR.md](CODE_SECURITY_KNOWN_LIMITS.pt_BR.md) item 11.

## Egress (`egress`)

| Estado | Regras |
| --- | --- |
| `external_opt_in` | `provider`, `model` e `tier` devem ser não vazios. |
| `local_only`, `unavailable` | `provider`, `model` e `tier` podem ser vazios; valores não vazios são apenas registrados. |

Origem do consentimento e digest do payload permanecem reservados para #240.

## Registro de achado (núcleo compatível com SARIF)

Cada achado inclui `rule_id`, `tool` de origem, `location` (`path` relativo ao repo em POSIX,
`start_line`, `end_line`, `snapshot_sha`), `tool_severity` e `candidate_state` (`suspected`,
`validating`, `confirmed`, `dismissed`, `inconclusive`).

**Caminho da localização (independente do SO):** não pode começar com `/`, não pode conter `\`, não pode
usar prefixo de unidade (`C:/…`) e não pode ter segmento `..` (`a/../b` é rejeitado; `a..b.go` é aceito).

**Ref de snapshot:** `location.snapshot_sha` deve ser igual a `head_sha` (snapshot da head) ou `base_sha`
(baseline).

**Estados candidatos e veredito:** achados `dismissed` permanecem no recibo para auditoria, mas não
levam o veredito a `findings`. `suspected`, `validating`, `confirmed` e `inconclusive` são **ativos** para
`Verdict()` / `HasFindings()`. `len(findings)` conta todas as linhas armazenadas, inclusive `dismissed`.

**Proveniência de confirmação (#239, não aplicada aqui):** trabalho futuro registrará quem confirmou um achado
(`deterministic` \| `human` \| `llm`) e recusará `candidate_state: confirmed` quando só houver fonte LLM.
`kp-receipt-validate` **ainda não** aplica essa regra; **`confirmed` não é confiável** sem proveniência.

## Invariantes do validador

1. Um achado só pode citar ferramenta com cobertura `completed`.
2. Ferramenta com cobertura `failed` nunca produz achado.
3. Zero achados ainda exige lista `tools[]` com cobertura por ferramenta.
4. Quando presente, `tools[].path` deve ser absoluto por regras independentes do SO: `/` inicial,
   `X:\` ou `X:/` no Windows, ou UNC `\\` — não caminho relativo ao repo (o mesmo recibo valida igual em
   Linux e Windows).

**Regra de exportação para `tools[].path`:** publique só o **basename** (ou omita `path`). `tools[].digest`
é hash dos **bytes do binário**, nunca do caminho; hash de caminho com nome de usuário é atacável por dicionário.

Objetos `egress` rejeitam chaves desconhecidas (por exemplo `content`) para que corpos de payload não
entrem no recibo.

## Semântica de veredito

O status do run é **calculado** por `Verdict()` a partir da cobertura, achados **ativos**,
`claims_dropped` e `inventory_truncated` — nunca é armazenado no JSON do recibo.

`Verdict()` (e o campo `verdict` de `kp-receipt-validate`) é **fail-closed**: **`incomplete` tem
prioridade sobre `findings`**. Se alguma ferramenta aplicável está `failed`, `not_installed` ou
`not_authorized`, ou `claims_dropped.count > 0`, ou `inventory_truncated` é true, o veredito é
`incomplete` mesmo com achados na lista. `not_configured` é bundle do operador ausente, não queda da ferramenta.

**Limpo exige execução:** veredito `clean` precisa de pelo menos uma ferramenta com cobertura `completed` e
zero achados **ativos**. Recibo com todas as ferramentas `not_applicable` e zero achados é `incomplete`, não
`clean`.

Use os acessores ortogonais para não perder sinal:

| Acessor | Significado |
| --- | --- |
| `Complete()` | Toda ferramenta aplicável chegou a `completed` ou `not_applicable`, sem claims descartadas. **Vacuamente true** quando todas as ferramentas são `not_applicable` (nada rodou). |
| `ActiveFindings()` | Achados que não estão `dismissed` e não são hits de privacidade sintéticos declarados (`tool` `data-boar`, `rule_id` `boar/*` com sufixo `.synthetic`, #235). |
| `HasFindings()` | `len(ActiveFindings()) > 0`. |

Exemplo: achados de um scanner `completed` mais um adaptador `failed` → `Verdict()` = `incomplete`,
`Complete()` = false, `HasFindings()` = true.

### JSON stdout de `kp-receipt-validate`

Em sucesso (saída 0), stdout é um objeto JSON:

| Campo | Significado |
| --- | --- |
| `valid` | Sempre `true` na saída 0. |
| `verdict` | String de `Verdict()` (`clean`, `findings`, `incomplete`). **Automatize gates neste campo**, não só em `no_tool_failed`. |
| `no_tool_failed` | Mesmo booleano de `Complete()` (nome honesto: `true` não significa que um scan rodou). |
| `has_findings` | `HasFindings()` (achados ativos, não `dismissed`). |
| `active_findings` | `len(ActiveFindings())`. |
| `total_findings` | `len(findings)` incluindo linhas `dismissed` mantidas para auditoria. |

## Veja também

- JSON Schemas em `schemas/`
- Exemplos golden em `go/kpreceipt/testdata/`
- [RELEASE_PROVENANCE.pt_BR.md](RELEASE_PROVENANCE.pt_BR.md) para contexto de build e SBOM
