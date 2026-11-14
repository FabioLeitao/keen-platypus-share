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

## Linha de alegação

Cada alegação inclui `severity` (`HIGH` / `MEDIUM` / `LOW`), `file`, `line`, `in_diff`,
`verdict` (`confirmed` / `refuted` / `unverified`), textos e o `tier` / `profile` que
gerou o veredito.

## Validação

- JSON Schema: `schemas/kp-phased-review-report.v1.schema.json`
- Go: `go/kpreview` — `ValidatePhasedReviewReport` e testes de paridade de enums
- FPC: testes de `BuildPhasedReviewReportJSON` em `fpc/tests/testkpreviewphased.pas`

## Consumidores

- **`kp-tui`** (strong PR / `--base`): passa `--json-out` para um arquivo temporário privado,
  renderiza a vista de resultado a partir do JSON e aciona `kp-code-review-pr-comment --from-report`
  para postagem opt-in (`docs/USAGE.pt_BR.md` §2).
- **`kp-code-review-pr-comment`**: `--from-report PATH --finding ID` (inline) ou `--summary`;
  `--dry-run` imprime `TARGET:` e `BODY:` sem chamar `gh`. Repo e PR vêm sempre dos campos do
  relatório.
