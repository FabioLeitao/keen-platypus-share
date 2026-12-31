# Índice da documentação

**English:** [README.md](README.md)

O Keen Platypus mantém a documentação humana em **`docs/`** e alguns guias na raiz do
repositório. Arquivos carregados em runtime por agentes (`AGENTS.md`, `skills/*/SKILL.md`)
permanecem somente em inglês conforme [ADR-0007](adr/ADR-0007-runtime-docs-english-only.md).

Use esta página para encontrar guias por tema e para trocar de idioma quando existir o par
**pt-BR**.

## Política de documentação (resumo)

Contrato completo: **[ADR-0011 — Política de documentação bilíngue](adr/ADR-0011-documentation-policy-bilingual.md)** (Accepted; Decisão 8 — docs de tier externo não usam link Markdown para `docs/plans/`; ver ADR-0011 e `tests/test_docs_external_no_plan_links.py`).

| Regra                    | Detalhe                                                                                                                                                                                                                     |
| -----                    | -------                                                                                                                                                                                                                     |
| Idioma canônico          | **Inglês** (`<nome>.md`) é atualizado primeiro quando o comportamento mudar.                                                                                                                                                |
| Português do Brasil      | Espelho em `<nome>.pt_BR.md` no mesmo diretório, sincronizado com o EN.                                                                                                                                                     |
| Alternância de idioma    | No topo dos **dois** arquivos quando houver par (ver ADR-0011).                                                                                                                                                             |
| Somente inglês (sem par) | `docs/plans/PLAN_*.md`, `PLANS_TODO.md`, `PLANS_HUB.md`, `DECISION_*.md`, corpos de `docs/adr/ADR-*.md`, `AGENTS.md`, cada `SKILL.md`, blocos gerados de planos, troff `docs/man/*.{1,5,7}` (ver par `docs/man/README.md`). |
| Locale                   | pt-BR usa vocabulário **brasileiro** (verificado por `tests/test_docs_bilingual_policy.py` e `tests/test_docs_pt_br_locale.py`).                                                                                            |

As fatias de migração **Qb3–Qb7** (issue #253 (dev repo issues #253))
entregaram pares EN/pt-BR para todos os guias Markdown humanos em escopo; `BACKLOG_DOCS` em
`tests/test_docs_bilingual_policy.py` está **vazio** no fechamento Qb7. Troff gerado em
`docs/man/*.1` / `*.5` / `*.7` permanece somente em inglês (ver ADR-0011); só
`docs/man/README.md` tem par pt-BR.

## Lint de Markdown

O KP aplica regras alinhadas ao SonarQube em **`tests/test_markdown_lint.py`** (MD009, MD012, MD024,
MD031, MD034, MD036, MD051, MD060; sem MD013 de comprimento de linha). Corrija espaços e cercas com:

```bash
python3 scripts/fix_markdown_sonar.py
```

Use **`--skip-md036`** quando for ajustar linhas só em negrito manualmente (por exemplo notas de
ratificação em ADRs). Revise o diff após renumeração MD029; restaure sequências reais quando a lista
não for estilo `1/1/1`.

**Fora do lint** (detalhes no módulo de teste): `AGENTS.md`, `skills/**` (estabilidade de hash de
`SKILL.md` em runtime, ADR-0007), `docs/plans/evidence/**` (registros literais) e `docs/adr/ADR-0000`
até `ADR-0010` (ADRs legados Accepted mudam só por emenda). Todo `*.md` / `*.mdc` rastreado pelo git
fora dessas exclusões entra no escopo.

O **`.markdownlint.jsonc`** na raiz só silencia plugins de editor (LazyVim/markdownlint); não é o gate
de CI. Integração em workflow do GitHub aguarda #265 (dev repo issues #265)
(aprovação do operador para mudar gate).

## Raiz do repositório

| Tema                        | Inglês                            | Português (pt-BR)                             |
| ----                        | ------                            | -----------------                             |
| Visão do projeto            | [README.md](../README.md)         | [README.pt_BR.md](../README.pt_BR.md)         |
| Registro de mudanças | [CHANGELOG.md](../CHANGELOG.md) | [CHANGELOG.pt_BR.md](../CHANGELOG.pt_BR.md) |
| Instalação e toolchain      | [SETUP.md](../SETUP.md)           | [SETUP.pt_BR.md](../SETUP.pt_BR.md)           |
| Uma missão ponta a ponta    | [QUICKSTART.md](../QUICKSTART.md) | [QUICKSTART.pt_BR.md](../QUICKSTART.pt_BR.md) |
| Regras de runtime do agente | [AGENTS.md](../AGENTS.md)         | — (somente inglês)                            |

## Uso e configuração

| Tema                          | Inglês                                   | Português (pt-BR)                                    |
| ----                          | ------                                   | -----------------                                    |
| CLI, pipeline, harness        | [USAGE.md](USAGE.md)                     | [USAGE.pt_BR.md](USAGE.pt_BR.md)                     |
| Config de scanner carregada   | [SCANNER_CONFIG_LOAD.md](SCANNER_CONFIG_LOAD.md) | [SCANNER_CONFIG_LOAD.pt_BR.md](SCANNER_CONFIG_LOAD.pt_BR.md) |
| Corpus hostil                 | [HOSTILE_CORPUS.md](HOSTILE_CORPUS.md) | [HOSTILE_CORPUS.pt_BR.md](HOSTILE_CORPUS.pt_BR.md) |
| Inventário de confinamento    | [CONFINEMENT.md](CONFINEMENT.md) | [CONFINEMENT.pt_BR.md](CONFINEMENT.pt_BR.md) |
| Detector de barra rebaixada   | [LOWERED_BAR.md](LOWERED_BAR.md) | [LOWERED_BAR.pt_BR.md](LOWERED_BAR.pt_BR.md) |
| Guia técnico                  | [TECH_GUIDE.md](TECH_GUIDE.md)           | [TECH_GUIDE.pt_BR.md](TECH_GUIDE.pt_BR.md)           |
| Solução de problemas          | [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | [TROUBLESHOOTING.pt_BR.md](TROUBLESHOOTING.pt_BR.md) |
| Páginas man (catálogo gerado) | [man/README.md](man/README.md)           | [man/README.pt_BR.md](man/README.pt_BR.md)           |

## Deploy

| Tema            | Inglês                               | Português (pt-BR)                                |
| ----            | ------                               | -----------------                                |
| Notas de deploy | [deploy/DEPLOY.md](deploy/DEPLOY.md) | [deploy/DEPLOY.pt_BR.md](deploy/DEPLOY.pt_BR.md) |

## Guias internos e do operador

| Tema                                 | Inglês                                         | Português (pt-BR)                                          |
| ----                                 | ------                                         | -----------------                                          |
| Missão e pipeline (“soul”)           | [SOUL.md](SOUL.md)                             | [SOUL.pt_BR.md](SOUL.pt_BR.md)                             |
| Playbook do operador                 | [OPERATOR_PLAYBOOK.md](OPERATOR_PLAYBOOK.md)   | [OPERATOR_PLAYBOOK.pt_BR.md](OPERATOR_PLAYBOOK.pt_BR.md)   |
| Lições aprendidas                    | [LESSONS_LEARNED.md](LESSONS_LEARNED.md)       | [LESSONS_LEARNED.pt_BR.md](LESSONS_LEARNED.pt_BR.md)       |
| Caso de assurance (mapeamento OWASP) | [ASSURANCE_CASE.md](ASSURANCE_CASE.md)         | [ASSURANCE_CASE.pt_BR.md](ASSURANCE_CASE.pt_BR.md)         |
| Proveniência de release              | [RELEASE_PROVENANCE.md](RELEASE_PROVENANCE.md) | [RELEASE_PROVENANCE.pt_BR.md](RELEASE_PROVENANCE.pt_BR.md) |
| Recibo de run code-security v1       | [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)         | [RECEIPT_SCHEMA.pt_BR.md](RECEIPT_SCHEMA.pt_BR.md)         |
| Inventário de repositório code-security v1 | [INVENTORY_SCHEMA.md](INVENTORY_SCHEMA.md) | [INVENTORY_SCHEMA.pt_BR.md](INVENTORY_SCHEMA.pt_BR.md) |
| PIPE (HITL; não publicado)           | [PIPE.md](PIPE.md)                             | [PIPE.pt_BR.md](PIPE.pt_BR.md)                             |
| Types e labels de issue              | [ISSUE_TAXONOMY.md](ISSUE_TAXONOMY.md)         | [ISSUE_TAXONOMY.pt_BR.md](ISSUE_TAXONOMY.pt_BR.md)         |
| **Este índice**                      | [README.md](README.md)                         | [README.pt_BR.md](README.pt_BR.md)                         |

## Planos e PMO (somente em inglês)

Planos são especificações de execução e permanecem **somente em inglês** (sem `PLAN_*.pt_BR.md`). Comece pelo hub:

| Recurso                           | Link                                                               |
| -------                           | ----                                                               |
| Hub de planos (tabela automática) | [plans/PLANS_HUB.md](plans/PLANS_HUB.md)                           |
| To-dos sequenciais                | [plans/PLANS_TODO.md](plans/PLANS_TODO.md)                         |
| Sprints e marcos                  | [plans/SPRINTS_AND_MILESTONES.md](plans/SPRINTS_AND_MILESTONES.md) |

## Registros de decisão de arquitetura (somente inglês)

Os corpos dos ADRs não são traduzidos. Índice:

| Recurso                          | Link                                                                                             |
| -------                          | ----                                                                                             |
| Índice de ADRs                   | [adr/README.md](adr/README.md)                                                                   |
| Política bilíngue (este esforço) | [adr/ADR-0011-documentation-policy-bilingual.md](adr/ADR-0011-documentation-policy-bilingual.md) |
