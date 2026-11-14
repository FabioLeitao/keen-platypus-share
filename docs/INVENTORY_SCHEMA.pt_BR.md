# Inventário de repositório para code-security (v1)

**English:** [INVENTORY_SCHEMA.md](INVENTORY_SCHEMA.md)

Esta página descreve o contrato JSON da saída do `kp-inventory`, validado por
`schemas/kp-inventory.v1.schema.json` e pela biblioteca Go `go/kp-inventory`. Execute
`kp-inventory <repo-root>` para emitir um documento JSON canônico no stdout (veja `kp-inventory(1)`).

O `kp-inventory` **não** é o `kp-recon` de rede (Stage 1 host/porta). Ele percorre um checkout
somente leitura: sem `git`, sem builds, sem hooks e sem executar binários da árvore alvo.

## Campos de nível superior

| Campo | Significado |
| --- | --- |
| `schema_version` | Deve ser `"1"`. |
| `tree` | Evidência somente relativa ao repositório (caminhos, manifests, dicas de IaC, contadores). |
| `signals[]` | Fatos estáveis para planejamento de ferramentas (`id`, `category`, `paths` ordenados). |
| `host_tools[]` | Adaptadores KP na allowlist no PATH do **host** (`LookPath` + `--version` apenas). |
| `limits` | Limites provisórios aplicados na varredura (abaixo). |
| `digest_tree_signals` | SHA-256 hex do JSON canônico de `tree` + `signals` (independente do host). |
| `digest_host_tools` | SHA-256 hex do JSON canônico de `host_tools` ordenado. |

O receipt v1 pode armazenar `inventory_digest` como campo opcional igual a `digest_tree_signals`
(aditivo; goldens de receipt existentes inalterados). Disponibilidade no host fica em `digest_host_tools`.
Quando `tree.scan.truncated` é true, `tree.scan.truncation_reasons` lista `file_bytes`, `file_count`, ou os dois, e o escritor do recibo define `inventory_truncated` e `inventory_truncation` (veja `go/kp-inventory/receipt.go`). Um arquivo grande marca `file_bytes` e a varredura continua. `file_count` interrompe a varredura.

## Limites da varredura (provisórios)

Constantes nomeadas em `go/kp-inventory/limits.go` (o operador pode ajustar depois):

| Constante | Valor atual | Função |
| --- | --- | --- |
| `MaxFileReadBytes` | 65536 (64 KiB) | Máximo de bytes lidos por arquivo regular no sniff. |
| `MaxWalkFiles` | 50000 | Máximo de arquivos regulares antes de truncar. |

## Allowlist de ferramentas no host

`host_tools[]` inclui **todos** os nomes em `AllHostToolNames` (ordenados), cada um com `available` e
`version` normalizada quando o adaptador responde a `--version` no host.

Os nomes são verificados em paridade com `schemas/kp-inventory.v1.schema.json` (enum `host_tool_name`).

## Determinismo e testes

Mesma árvore commitada ⇒ mesmo `digest_tree_signals` em qualquer máquina. `host_tools` pode variar;
compare `digest_host_tools` só com ambiente controlado.

Testes herméticos e goldens definem `KP_INVENTORY_HERMETIC_HOST=1` para marcar todas as ferramentas
como indisponíveis e versão vazia (bytes estáveis no CI).

## Categorias de sinal

| Categoria | Exemplos |
| --- | --- |
| `language` | `lang.go`, `lang.python` |
| `manifest` | `manifest.go.mod`, `manifest.package.json` |
| `lockfile` | `lockfile.go.sum` |
| `framework` | Dicas só por evidência (sem inferência de CVE) |
| `build` | `build.makefile`, `build.maven` |
| `iac` | `iac.dockerfile`, `iac.terraform` |
| `ci` | `ci.github_actions` |
| `boundary` | `vendor`, `node_modules`, caminhos gerados |

## Relacionados

- Contrato de receipt: [RECEIPT_SCHEMA.pt_BR.md](RECEIPT_SCHEMA.pt_BR.md)
- Lista de adaptadores e semântica de cobertura: [CODE_SECURITY_ADAPTERS.pt_BR.md](CODE_SECURITY_ADAPTERS.pt_BR.md)
- Design da missão: `docs/adr/ADR-0013-code-security-mission-design.md`
