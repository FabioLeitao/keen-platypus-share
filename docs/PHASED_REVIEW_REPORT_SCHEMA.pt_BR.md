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
| `counters` | Arquivos, contagem de alegações, pulos por limite. `format_errors` é opcional e conta respostas de candidatos ou de veredito fora do contrato. |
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
  do diff. `code` é `lockfile`, `binary`, `max_file_bytes` (`KP_REVIEW_PHASED_MAX_FILE_BYTES`)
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
