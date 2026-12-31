# Relatório JSON da revisão faseada (v1)

Esta página descreve o relatório legível por máquina gravado por `kp-review-phased` quando
`--json-out CAMINHO` está definido (`schemas/kp-phased-review-report.v1.schema.json`). **Não**
é o recibo de execução de code-security (`kp-run-receipt.v1`); registra alegações, vereditos
e contadores da revisão LLM faseada para a TUI e automação.

## Produtor

- **Comando:** `kp-review-phased --pr N --repo OWNER/REPO` ou `--base REF [--repo ...]`
- **Flag:** `--json-out CAMINHO` — cria `CAMINHO` de forma exclusiva com modo `0600` (Unix).
  Se o arquivo já existir, a execução falha fechada com erro em stderr.
- **Stdout:** Progresso legível e relatório markdown (apenas para o log da TUI).

## Campos obrigatórios no topo

| Campo | Significado |
| --- | --- |
| `schema_version` | Sempre `"1.0"` para este schema. |
| `pass_id` | Id do passe da matriz (`--pass-id` ou padrão). |
| `repo` | Slug `owner/repo` em minúsculas. |
| `head_sha` | Commit revisado em hex de 40 caracteres (`000…0` se desconhecido). |
| `status` | Resultado da execução (enum no schema). |
| `counters` | Arquivos, contagem de alegações, pulos por limite. `format_errors` é opcional e conta respostas de candidatos ou de veredito fora do contrato. `syntax_false_positives`, `redaction_artifacts` e `syntax_unchecked` (keen-platypus#533), opcionais, contam as alegações de sintaxe confirmadas que o KP refutou porque o arquivo Python real do head compila, que refutou porque a linha citada chegou redigida ao modelo e não há parser para o arquivo, e as que ficaram sem checagem no arquivo real. |
| `tiers_used` | Etiquetas únicas de tier/perfil/transporte usadas. |
| `claims` | Linhas por alegação (pode ser vazio). |

`pr` e `base_ref` são JSON `null` quando não se aplicam. `isolated_files` é opcional:
cada item é `{path, reason}` para um caminho alterado deixado fora da revisão (keen-platypus#372).
`calls` é opcional: `{label, secs, skill_loaded}` por chamada da escada. `secs` são os mesmos
segundos que o markdown imprime como `em Ns` (keen-platypus#386). `skill_loaded` é verdadeiro
só quando o prompt da chamada embutiu o `SKILL.md` exigido (keen-platypus#389). O schema do
recibo de code-security continua 1.2.

## O que a revisão deixou de olhar (keen-platypus#464)

Presentes quando o estágio 2 rodou, talvez vazios; ausentes no `tier0_only`. Os dois são
aditivos: um relatório sem eles continua válido.

- `skipped_files`: um `{path, reason, code}` por arquivo que o estágio 2 não revisou, na ordem
  do diff. `code` é `lockfile`, `binary` (só quando o git o declara no cabeçalho do diff do
  arquivo, antes do primeiro hunk: `Binary files X and Y differ` ou `GIT binary patch`; o conteúdo
  do diff nunca faz um arquivo binário, 5.38), `max_file_bytes` (`KP_REVIEW_PHASED_MAX_FILE_BYTES`)
  ou `max_files` (`KP_REVIEW_PHASED_MAX_FILES`); `reason` é o texto pt-BR da seção `skipped`
  do stdout. Esses arquivos não entram em `isolated_files`, que continua só com o isolamento
  de grounding do `kp-diff-prep`: um consumidor que conta isolado como cobertura incompleta
  não pode ver uma mudança só de lockfile como incompleta.
- `capped_claims`: um `{severity, file, line, claim, cap}` por alegação cortada pelo
  `KP_REVIEW_PHASED_MAX_CLAIMS`. `cap` é `per_answer` (além do limite de uma resposta; traz
  também `stage` e `source_file`, o arquivo do diff perguntado) ou `total` (além do orçamento
  da execução depois da ordenação por severidade, as de menor). Uma alegação cortada nunca
  está em `claims`.
- `counters.skipped_by_cap` conta **alegações**, nunca arquivos: é igual a
  `len(capped_claims)` e vale 0 quando nenhuma chamada do estágio 2 teve sucesso. Os arquivos
  além do limite são os `skipped_files` com `code` `max_files`.

A linha do corte total no stdout não muda, byte a byte
(`  - N alegação(ões) de menor severidade não validadas (KP_REVIEW_PHASED_MAX_CLAIMS=M)`); o
corte por resposta ganha uma linha própria no log das chamadas, que não casa com ela.

## Modelo e tokens de cada chamada (keen-platypus#465)

Tudo opcional; um relatório antigo continua válido.

- Os itens de `calls[]` podem trazer `profile` (o perfil tentado, `(ativo)` para o ativo),
  `session_id`, `model_requested` (`""` quando o KP não pediu modelo), `models_responded` (os
  modelos que responderam, de uma fonte só; nunca o pedido nem o do perfil), `model_source`
  (`session` > `proxy` > `alias`; `alias` sempre que `models_responded` está vazio), `model_alias`
  (o modelo pedido, senão o do perfil), `proxy_join` (`off`, `unavailable`, `not_consulted`,
  `matched`, `ambiguous`, `no_match`), `providers_responded` (os `platform` do proxy quando a fonte
  é `proxy`), `usage_source` (`session_events`, `transport`, `none`) e, quando há fonte de tokens,
  `prompt_tokens`, `completion_tokens`, `cached_tokens` e `total_tokens`.
- `claims[].opinions`: um `{stage, profile, models_responded, model_source, model_alias, kind,
  note}` por linha per_claim que chamou o harness, e para a segunda opinião que recusou sem chamar
  (`kind` `unverifiable`, `profile` `""`, o motivo em `note`). `kind` é `confirmed`, `refuted`,
  `unverifiable`, `unparseable` ou `call_failed`. `verdict`, `tier` e `profile` da alegação seguem
  a ADR-0015: confirmada pelo `validate` e refutada pela `second_opinion` fica
  `refuted`/`second_opinion`, e `opinions` guarda as duas respostas.
- `claims[].kp_check` (opcional, keen-platypus#533): `{kind, reason}`, a checagem própria do KP
  sobre uma alegação de sintaxe, separada da nota do modelo. `kind` é `falso_positivo_sintaxe`
  (refutada: o arquivo Python real do head compila), `redaction_artifact` (refutada: a linha citada
  chegou redigida ao modelo), `sintaxe_nao_checada` (confirmada: o arquivo real não foi checado) ou
  `sintaxe_citada_arquivo_compila` (confirmada: a alegação só cita sintaxe junto com outro efeito e o
  arquivo Python real compila; o KP anota e nunca descarta). Só a alegação inteira na gramática
  fechada do contrato 17 de `docs/desenho/5.45.md` é refutada; o último `kind` conta em `confirmed`
  e em nenhum de `syntax_false_positives`, `redaction_artifacts` e `syntax_unchecked`.

## Orçamento da rodada, disjuntor e sonda (keen-platypus#498)

Todos opcionais e aditivos; presentes só no relatório de uma rodada em que o estágio 2 rodou.

- `tiers[]`: um `{profile, calls, ok, secs, breaker}` por perfil chamado, na ordem da primeira
  chamada, com a sonda do tier 1. `breaker` é `closed` ou `open`; com `open`, `breaker_class` é a
  classe que o abriu (`usage_limit`, `timeout`, `rate_limit`, `empty_answer`, `harness_error`,
  `no_tools`, `budget_exhausted`, `format_error`).
- `probe`: `{profile, result, secs}` da sonda do tier 1; `result` é `ok`, `failed` (com
  `class`), `skipped` (um portão pulou o 1º tier) ou `off` (`KP_REVIEW_PHASED_PROBE=0`).
- `budget`: `{deadline_s, pct, budget_s, elapsed_s, exhausted}`, só quando
  `KP_REVIEW_PHASED_DEADLINE_S` ligou o orçamento. Desde a 5.44 (keen-platypus#530) leva também,
  opcionais e escritos sempre que o `budget` é escrito: `call_cap_s` e `probe_cap_s` (≥ 1, o teto
  por chamada de uma pergunta e da sonda a um perfil externo, `KP_REVIEW_PHASED_CALL_CAP_PCT` e
  `KP_REVIEW_PHASED_PROBE_CAP_PCT` do orçamento; desde a keen-platypus#533 o teto da pergunta tem
  padrão 100%, então `call_cap_s` é igual a `budget_s`, a menos que o operador o baixe), `capped_calls` (≥ 0, as chamadas cortadas pelo
  teto, com a sonda e as repetições) e `retried_calls` (≥ 0, as repetições de uma pergunta cortada
  que chegaram ao perfil; nunca acima de `capped_calls`). Uma repetição é mais um item de `calls[]`.
  Desde a 5.36, uma rodada `--pr` ou `--base` cujo orçamento do LLM começa no fim do estágio 1 grava
  também `stage1_s` (≥ 0, segundos do estágio 1, fora do orçamento) e `llm_elapsed_s` (≥ 0, segundos
  desde o início do orçamento do LLM); `elapsed_s` segue sendo a rodada inteira. Os dois são opcionais,
  e os relatórios antigos seguem válidos.
  Desde a 5.45 (keen-platypus#533), `parallel` (inteiro ≥ 1, opcional) registra o
  `KP_REVIEW_PHASED_PARALLEL` da rodada. Ausente = relatório antigo ou execução serial.
  Desde a keen-platypus#553, `top_call` (opcional) diz qual chamada gastou mais segundos, só quando o
  orçamento ou o teto por chamada cortou algo: `{profile, stage, call, calls, secs, outcome}`. `stage` é
  o estágio da matriz, `probe` ou `unknown`; `call` é a posição entre as `calls` da rodada (com a sonda e
  as repetições); `outcome` é `ok` ou a classe da falha. Nunca traz o nome do arquivo. No stdout sai como
  `- maior gasto do prazo: perfil <profile>, <stage>, chamada <call> de <calls>, <secs>s (<outcome>)`.
- `calls[].files` (inteiro ≥ 1, opcional): quantos arquivos do diff o lote `candidates` cobriu na
  chamada. Omitido quando a chamada não é em lote (consumidores que precisam de número assumem 1).
- `reserve_used`: os perfis que responderam a alguma pergunta num tier que não era o 1º da escada
  dela (a linha `- reserva usada:` do stdout).
- `calls[].ok` (respondeu dentro do contrato) e, com `ok` falso, `calls[].failure` (a classe). A
  sonda nunca entra em `calls[]`.

## Sinais e resultado (keen-platypus#499)

`signals[]` e `outcome` estão em todo relatório escrito; `unanswered[]`, quando o estágio 2 rodou.
O KP não emite veredito: `outcome` é o resultado dele, e o veredito
(`achados`/`sem-achados`/`inconclusivo`) continua de quem chama.

- `signals[]`: uma entrada por sinal, nesta ordem: as alegações (`claim-<n>`, o mesmo `id` de
  `claims[]`), as alegações cortadas (`capped-<n>`, posição em `capped_claims[]`) e os achados
  classificados dos scanners do estágio 1 (`scanner-<n>`). Campos: `id`, `source` (`llm` ou
  `scanner`), `stage` (o estágio da matriz que levantou a alegação; `stage1` para scanner),
  `tool` (o perfil que levantou, `(ativo)` para o ativo; o `source_type` do scanner), `rule`
  (`""` para `llm`; o `pattern` do scanner), `file`, `line`, `severity` (`HIGH`, `MEDIUM`, `LOW`,
  ou `UNKNOWN` para uma sensibilidade de scanner fora delas), `state` e, só com `not_evaluated`,
  `reason`. Sem o texto da alegação, a evidência ou a refutação: eles ficam em `claims[]`.

  | `state` | Quando |
  |---|---|
  | `validated` | veredito combinado `CONFIRMED` |
  | `refuted` | veredito combinado `REFUTED` (inclusive o da checagem determinística) |
  | `not_evaluated` | uma pergunta `per_claim` da alegação ficou sem resposta (`reason` da primeira), ou a alegação foi cortada (`claim_cap`) |
  | `unverifiable` | uma pergunta `per_claim` respondeu, sem veredito |
  | `raw` | nenhuma pergunta `per_claim` se aplicou; todo achado de scanner |

  Limite conhecido: só os achados que o tier-0 classifica viram sinal.
- `unanswered[]`: um `{stage, target, reason}` por pergunta da matriz que ficou sem resposta
  válida, na ordem em que foi feita; `target` é o arquivo (`per_file`) ou o `id` da alegação
  (`per_claim`). `reason` é `budget_exhausted`, `call_capped` (a última falha da escada foi um
  corte pelo teto por chamada, 5.44), `breaker_open`, `external_not_authorized`, `format_error` ou
  `harness_error`; uma pergunta `call_capped` também põe `budget_exhausted` em `outcome.reasons`, e o
  sinal da alegação fica `not_evaluated` com motivo `call_capped`. Os itens `per_file` são o `calls_failed` do stdout; a sonda
  nunca aparece. O consentimento só marca a pergunta quando foi ele que a deixou sem resposta: com
  um tier externo pulado pelo consentimento e o orçamento esgotado antes do tier seguinte, o motivo
  é `budget_exhausted`, e a pergunta não conta para o status `external_not_authorized` (5.27,
  revisa esta regra da 5.25).
- `outcome`: `{conclusive, reason, reasons}` (e `chronic`, abaixo). `reasons` lista, nesta ordem
  de precedência, todo motivo que vale: `run_error` (status `error`), `external_not_authorized`,
  `tier_blocked` (pergunta pulada por disjuntor aberto), `budget_exhausted`, `harness_error`,
  `format_error`, `nothing_reviewed`, `llm_not_run` (`tier0_only`), `unverified_claims`,
  `claims_capped`, `files_skipped` (só `max_files` e `max_file_bytes`; como o lockfile, o binário
  não conta — 5.38) e `files_isolated`. Um status diferente de `ok` sem nenhum deles recebe `harness_error`.
  `reason` é `reasons[0]` ou `null`; `conclusive` é verdadeiro só quando `reasons` é vazio, e aí
  `status` é `ok` e `unanswered` é vazio.
  Um arquivo do Estágio 2 em `unanswered` nunca deixa o `status` em `ok`: ele sai `partial` quando alguma
  chamada respondeu (5.45, contrato 12).

  | Nome na issue | `outcome.reason` |
  |---|---|
  | `tier-bloqueado` | `tier_blocked` |
  | `prazo` | `budget_exhausted` |
  | `cobertura-parcial` | `files_skipped`, `claims_capped`, `files_isolated` |
  | `erro-de-ferramenta` | `harness_error`, `run_error` |
  | `cano-ocupado` | não é do KP (o KP não roda) |

O relatório passa a ser escrito também num `error` de dentro do estágio 2 (status `error`,
`run_error`, saída 1 como antes). As saídas antes do estágio 2 (uso, tabela de famílias,
preparação) continuam sem relatório: são recusas com motivo enumerado (abaixo).

## O estágio 1 primeiro (keen-platypus#515)

No modo PR o estágio 1 determinístico (`kp-code-review` e os scanners) é resultado próprio: os
achados saem antes de qualquer chamada ao LLM, e um LLM cortado ou com falha nunca os apaga.

- **Stdout, na hora.** Depois do último ponto de recusa (grounding, diff, tier-0,
  `tier0_required`, matriz, transporte) e antes da primeira chamada do estágio 2, o KP escreve e
  descarrega este bloco, antes do marcador `## Phased result` (o `--baseline-report` não o compara):

  ```text
  === kp-review-phased: estágio 1 (determinístico) ===
  - **stage1:** complete files=50/50 findings=7
  - HIGH fpc/x.pas:120 sqlalchemy-execute-raw-query (semgrep)
  ```

  Uma linha por sinal do scanner, na ordem de arquivo e de linha: severidade, `arquivo:linha`,
  regra e ferramenta. Nunca o trecho casado. Uma recusa não imprime o bloco. Depois do marcador, o
  stdout termina com
  `- **outcome_stages:** stage1=<estado> findings=<n> files=<lidos>/<total> · llm=<estado>[ reason=<m>]`.
- **Relatório provisório.** No mesmo ponto o `--json-out` é gravado com `status: partial`, sem
  alegações, `outcome.reason: llm_not_run`, `outcome.llm.state: in_progress` e todos os sinais do
  scanner. O relatório final o substitui (um temporário exclusivo no mesmo diretório e
  `rename(2)`, então nunca existe um relatório pela metade). Um processo morto pelo `timeout` de
  quem chama deixa o provisório e o bloco no stdout.
- **`outcome.stage1`:** `{state, files_scanned, files_total, findings}`. `state` é `complete`
  (todo arquivo alterado, fora os removidos, varrido), `partial` (um arquivo ficou de fora) ou
  `not_run`. `findings` conta os `signals[]` com `source: scanner`.
- **`outcome.llm`:** `{state, reason}`. `state` é `complete`, `partial` (algum motivo do LLM
  abaixo, ou status diferente de `ok`), `not_run` (`tier0_only`) ou `in_progress` (só no
  provisório). `reason` é o primeiro de `outcome.reasons` que é do LLM (`external_not_authorized`,
  `tier_blocked`, `budget_exhausted`, `harness_error`, `format_error`, `llm_not_run`,
  `unverified_claims`, `claims_capped`); ausente quando nenhum é. `conclusive`, `reason` e a
  precedência não mudam. "Conclusivo no estágio 1, parcial no LLM" se lê como
  `stage1.state == "complete"` e `llm.state != "complete"`.
- **Status e código de saída com o estágio 1 completo (correção da 1ª rodada real, #515):** quando
  toda chamada ao LLM falhava (`budget_exhausted` incluído), a rodada terminava com
  `status: failed` e saída 1. Com `outcome.stage1.state: complete`, ela agora termina com
  `status: partial` e saída 0: os achados do estágio 1 são resultado, o LLM é enriquecimento.
  `external_not_authorized`, um estágio 1 que não está completo e os modos sem estágio 1 (`--base`,
  `--issue`) mantêm o status e a saída de antes. Um cano que lê o código de saída vê 0 no lugar de
  1 nesse caso; as recusas (`stage1_failed` incluída) não mudam: saída 1, sem relatório, a mesma
  linha `kp-bin:` no stderr.
- **Estágio 1 em paralelo:** um `kp-code-review` por arquivo alterado, até
  `KP_REVIEW_PHASED_STAGE1_PARALLEL` ao mesmo tempo (1..32; padrão `min(8, CPUs)`; `1` é a
  execução em série). Cada filho tem o próprio diretório privado para o JSON dos scanners; os
  resultados são juntados na ordem dos arquivos, então o bloco, os `signals[]` e os prompts do
  estágio 2 são byte a byte os da execução em série. Um arquivo que falha continua sendo a recusa
  `stage1_failed`, nomeada pelo arquivo de menor índice que falhou.
- **Prazo e orçamento do LLM:** o estágio 1 é limitado pelo prazo (`KP_REVIEW_PHASED_DEADLINE_S`,
  contado do início da rodada): cada arquivo recebe `min(300 s, o que resta)`. O orçamento do LLM
  (a mesma parte `KP_REVIEW_PHASED_BUDGET_PCT` do prazo) conta a partir do fim do estágio 1, nunca
  além do prazo. `budget.budget_s` é essa parte; `budget.elapsed_s` continua o tempo desde o início.
- **Estágio 1 cortado pelo prazo:** os filhos em voo são mortos e nenhum novo começa; o estágio 2
  não roda. O relatório diz `status: partial`, sem alegações, `outcome.stage1.state: partial`,
  `outcome.llm.state: not_run`, e cada arquivo não varrido em `unanswered[]` (`stage: stage1`,
  `reason: budget_exhausted`). Saída 0.
- **Os sinais do estágio 1, para quem lê o relatório (o cano, por exemplo):** cada achado
  classificado de scanner é uma entrada de `signals[]` com `id` `scanner-<n>`, `source`
  `scanner`, `stage` `stage1`, `tool` (o scanner: `ruff`, `bandit`, `shellcheck`, `gitleaks`,
  `semgrep`), `rule` (o padrão classificado), `file` (relativo à árvore revisada), `line`
  (dígitos, ou `""`), `severity` (`HIGH`, `MEDIUM`, `LOW` ou `UNKNOWN`), `state` `raw` e, nos modos
  PR e base, `tier0`.
- **`--diff-only`:** o estágio 1 também roda. Sem checkout, o KP lê cada arquivo alterado na
  cabeça do PR por `gh api .../contents/<caminho>?ref=<cabeça>` para um diretório privado,
  removido no fim da rodada. Um arquivo que a API não devolve fica de fora (`stage1.state:
  partial`, aviso no stderr); isso não recusa a rodada.

## O tier-0 no relatório (keen-platypus#504)

O tier-0 (Remora, licenciado) é opcional: ausente ou sem licença é um caso normal, nunca um erro
genérico. Todo relatório das entradas PR e base tem `outcome.tier0` = `{state, cause, effect}`, e
todo sinal `source: scanner` tem `tier0` (o mesmo `state`; é o tier-0 que julga o manifesto dos
scanners; o sinal continua `raw`). Os sinais `llm` não têm `tier0`.

| `state` | Quando | `cause` |
|---|---|---|
| `resolved` | o Remora respondeu `monitor` com cobertura completa; a rodada fecha em `tier0_only`, sem LLM | nenhuma |
| `escalated` | o Remora respondeu e a rodada vai para o LLM | nenhuma |
| `skipped` | `KP_REVIEW_SKIP_CLJ=1` | nenhuma |
| `absent` | o Remora não está instalado | `remora_not_installed`, `clojure_missing` |
| `unlicensed` | sem licença válida (conferida antes da instalação: uma máquina sem as duas sai `unlicensed`) | `license_missing`, `license_invalid`, `trust_anchor_missing` |
| `failed` | instalado e licenciado, sem decisão | `timeout`, `process_exit`, `no_decision`, `invalid_response` |

`effect` é `closed_without_llm` exatamente com `resolved` (e `status` `tier0_only`), senão `none`:
todo outro estado segue o caminho do `escalated`, com o mesmo status, outcome, alegações e sinais.
Nenhum estado vira motivo de `outcome.reasons`: uma máquina sem assinatura tem rodadas conclusivas
como qualquer outra. O stdout do estágio 2 ganha `- tier-0: <state>[ (<cause>)]` antes das linhas
`- tier ` (ignorada pelo `--baseline-report`). No recibo do `--base`, o `kp-review-clj-tier0` sai
`not_installed` (absent), `not_authorized` (unlicensed), `failed`, `not_applicable` (skipped) ou
`completed`; o veredito continua `incomplete` sem o tier-0.

## Recusas e o log por execução (keen-platypus#504)

**Recusa.** Toda saída diferente de 0 antes de o outcome ser calculado (nas entradas issue e
portas, antes da primeira escada) termina o stdout com uma linha,
`kp-review-phased: refused reason=<reason>[ arg=<arg>]`
(`^kp-review-phased: refused reason=([a-z0-9_]{1,40})( arg=([A-Za-z0-9_-]{1,40}))?$`). O código de
saída e o stderr não mudam (as linhas `grounding: …` e `kp-bin: kp-code-review falhou` continuam
lá), nenhum `--json-out` é escrito e nenhuma linha vai ao histórico. O `arg` é o nome da opção
recusada (`unknown` para uma desconhecida, `positional` para um argumento a mais), nunca o valor.

| `reason` | Saída | Quando |
|---|---|---|
| `usage_error` | 2 | as opções (`arg`: `--pr`, `--repo`, `--base`, `--issue`, `--log-dir`, `unknown`, `positional`…) |
| `config_error` | 2 | transporte, escada, matriz |
| `tool_missing` | 1 | `gh` ou o harness (`arg`) ausente |
| `family_table_refused` | 1 | a tabela de famílias do KP instalado (5.12) |
| `gh_failed` | 1 | `gh api …/files` |
| `checkout_missing`, `repo_mismatch`, `ref_mismatch` | 2 | grounding (os códigos do `GroundingCheck`; um SHA que não é o head da PR é `ref_mismatch`) |
| `prep_failed` | 1 | `kp-diff-prep`, temporários, o diff da base |
| `stage1_failed` | 1 | um `kp-code-review` falhou (o `kp-alvo-falhou` do cano) |
| `tier0_required` | 1 | `KP_REVIEW_CLJ_REQUIRED=1` onde o tier-0 está indisponível |
| `diff_unavailable` | 1 | o diff do PR depois do tier-0 |
| `unclassified` | 1 ou 2 | qualquer outra saída antes do estágio 2 |

**Log por execução** (`--log-dir DIR`, `schemas/kp-phased-run-log.v1.schema.json`). O diretório tem
de existir e ser um diretório de verdade (link é recusado); o KP cria
`DIR/kp-review-phased-<yyyymmdd>T<hhnnss>Z-p<pid>.jsonl` (começo em UTC, `O_EXCL`, `O_NOFOLLOW`,
`0600`) e escreve `kp-review-phased: log=<caminho>` no stderr. Um `--log-dir` inutilizável é a
recusa `usage_error arg=--log-dir` (saída 2, sem log); fora de UNIX, o mesmo. Uma linha JSON por
evento, só ASCII, gravada com um `write` assim que o evento termina (o KP morto por `timeout`
deixa o que fez): `start` (`at`, `entry`, `pid`), `call` com `kind: tool` (todo processo: `stage`
`prep`, `stage1`, `tier0` ou `stage2`, `cmd`, `exit`, `ms`, `result`, `reason`) ou `kind: model`
(todo tier da escada tentado ou pulado: `stage`, `tier`, `profile`, `transport`, `ms`, `result`
`ok`, `invalid`, `failed` ou `skipped`, `reason`; no `exec`, também `cmd` e `exit`), `tier0`
(`state`, `cause`, `ms`) e um `outcome` final (`exit`, `refused` e `reason`/`arg` ou `status`,
`conclusive`, `reason`, `reasons`, `tier0`). Um log sem `outcome` é um processo que morreu. O `cmd`
é uma lista permitida, nunca o argv: o nome-base do executável, nomes de opção (`--opção=<v>`), o
2º e o 3º elementos quando são subcomandos, `<v>` para o resto. Nenhum stdin, saída, texto de erro,
ambiente ou prompt chega ao log. Uma escrita que falha no meio é uma linha no stderr
(`kp-review-phased: log indisponível: <motivo>`) e o log para; a rodada não muda.
`kp-phased-report-validate --log <arquivo>` confere um log.

## Histórico do autodiagnóstico (keen-platypus#499)

Toda rodada que calcula um `outcome` acrescenta uma linha a um histórico local:
`{"v":1,"at":"<UTC>","mode":"pr|base","repo":"<owner/repo ou vazio>","conclusive":<bool>,"reason":<enum ou null>}`.
Nada mais: nenhum texto do PR, do modelo ou de caminho. Desde a keen-platypus#553, uma rodada cortada
pelo orçamento ou pelo teto por chamada leva também `"budget_s":<int>` e `"top_call":{…}`, o objeto de
`budget.top_call`; `v` segue 1, e as linhas antigas seguem válidas. O arquivo é
`KP_REVIEW_PHASED_HISTORY` (`off` desliga histórico e autodiagnóstico), padrão
`${XDG_STATE_HOME:-$HOME/.local/state}/kp/review-phased-history.jsonl`, um por usuário e máquina.
Os diretórios são criados `0700`, o arquivo `0600`, aberto com `O_NOFOLLOW` (um link é recusado) e
escrito num único `write`; acima de 1 MiB ele vira `<arquivo>.1`. Quando as últimas
`KP_REVIEW_PHASED_CHRONIC_N` linhas (2..50, padrão 3) são válidas, não conclusivas e pelo mesmo
motivo, o stdout ganha `- autodiagnóstico: inconclusivo crônico: <reason> nas últimas <N>
rodadas; causa provável: <dica>` e `outcome.chronic` é `{runs, reason, hint}`. Ele só informa: nada
roda de novo, e o `status` e o código de saída não mudam. Qualquer falha do histórico é uma linha
no stderr (`histórico do autodiagnóstico indisponível: <motivo>`) e nenhum autodiagnóstico.
As linhas das rodadas fechadas pelo tier-0 (`llm_not_run`) ficam no histórico, mas não contam nem
interrompem a sequência: as últimas N linhas são as N últimas válidas sem elas, e uma rodada
`llm_not_run` nunca dispara o aviso (5.27). O estado do tier-0 nunca é motivo, então uma máquina
sem assinatura grava `"conclusive":true` nas rodadas limpas. Fora de UNIX o histórico fica
desligado em silêncio, como com `off`. As recusas não gravam linha.

## Codificação

O arquivo é só ASCII: todo caractere fora do ASCII é um escape `\uXXXX` (um par substituto
acima de U+FFFF) escrito a partir dos bytes UTF-8, então ele é UTF-8 válido com qualquer locale
ou entrada. Uma sequência de bytes que não é UTF-8 na origem (resposta do modelo, caminho do
git) vira um caractere, nunca um byte inválido. Leia com um decodificador JSON, não com `grep`
de texto acentuado. O corpo do `kp-code-review-pr-comment` é UTF-8 com os textos do relatório.

## Linha de alegação

Cada alegação inclui `severity` (`HIGH` / `MEDIUM` / `LOW`), `file`, `line`, `in_diff`,
`verdict` (`confirmed` / `refuted` / `unverified`), textos e o `tier` / `profile` que
gerou o veredito.

## Validação

- JSON Schema: `schemas/kp-phased-review-report.v1.schema.json`
- Go: `go/kpreview` — `ValidatePhasedReviewReport` e testes de paridade de enums;
  `go/kpreview/cmd/kp-phased-report-validate <arquivo>` decodifica recusando campo desconhecido
  e depois valida (sai 0 e `ok`, 1 inválido, 2 ilegível). Só ponto de entrada de teste, não vai
  na release.
- FPC: testes de `BuildPhasedReviewReportJSON` em `fpc/tests/testkpreviewphased.pas`

## Consumidores

- **`kp-tui`** (strong PR / `--base`): passa `--json-out` para um arquivo temporário privado,
  renderiza a vista de resultado a partir do JSON e aciona `kp-code-review-pr-comment --from-report`
  para postagem opt-in (`docs/USAGE.pt_BR.md` §2).
- **`kp-code-review-pr-comment`**: `--from-report PATH --finding ID` (inline) ou `--summary`;
  `--dry-run` imprime `TARGET:` e `BODY:` sem chamar `gh`. Repo e PR vêm sempre dos campos do
  relatório.
