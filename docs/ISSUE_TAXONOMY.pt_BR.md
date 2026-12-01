# Taxonomia de issues — types e labels

**English:** [ISSUE_TAXONOMY.md](ISSUE_TAXONOMY.md)

**Refs:** [keen-platypus#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254) (documentar e aplicar taxonomia), [#253](https://github.com/FabioLeitao/keen-platypus-share/issues/253) (pares bilíngues).

Esta página é o contrato dos **types de issue do GitHub** (nível organização: Task, Feature, Bug) e dos **labels do repositório** em `DataBoar/keen-platypus`. Não substitui texto de plano em `docs/plans/` nem corpos de ADR em `docs/adr/`.

## Escopo

- **Types** respondem “que tipo de trabalho é este?” (um type por issue; obrigatório em toda issue nova).
- **Labels** respondem “onde isso vive?” (área), “qual a forma do entregável?” (forma) ou housekeeping do GitHub (triagem, comunidade).
- Relabel em massa de issues existentes usa **mapa revisado** com dry-run antes de gravar ([#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254)); este documento não embute esse mapa.

## Types de issue no GitHub

O repositório usa os três types da organização. Escolha **exatamente um** por issue.

| Type        | Use quando                                                                                                                                                                                    | Exemplos                                                                                                  |
| ----        | --------                                                                                                                                                                                      | --------                                                                                                  |
| **Task**    | Trabalho concreto e delimitado — implementação, docs, planos, spikes, CI ou passos de runbook do operador em que o resultado é “feito”, não “nova superfície de produto”.                     | Slice de doc, refresh de plano, correção de harness, spike com conclusão escrita, aplicar mapa de labels. |
| **Feature** | **Capacidade** nova ou ampliada, comportamento visível ao usuário, ou ideia de roadmap ainda não fatiada em uma task única.                                                                   | Comando `kp-*` novo, desenho do Stage 5, guarda-chuva de epic antes das tasks filhas.                     |
| **Bug**     | Algo está **errado** em relação ao comportamento acordado — regressões, saída incorreta, gate quebrado ou **defeito de segurança** (trate vulnerabilidades como Bug, não como type separado). | Teste bats falhando em `main`, caminho de vazamento de segredo, hook corrompendo config do repo.          |

**Não são types:** labels como `epic`, `discussion` ou `question` classificam forma ou processo; não substituem Task / Feature / Bug.

## Labels do repositório

Todos os labels abaixo existem no repositório hoje. Nomes e descrições foram copiados do GitHub (`gh label list`); não renomeie na prosa.

### Labels padrão do GitHub

| Label              | Descrição                                  |
| -----              | ---------                                  |
| `bug`              | Something isn't working                    |
| `documentation`    | Improvements or additions to documentation |
| `duplicate`        | This issue or pull request already exists  |
| `enhancement`      | New feature or request                     |
| `good first issue` | Good for newcomers                         |
| `help wanted`      | Extra attention is needed                  |
| `invalid`          | This doesn't seem right                    |
| `question`         | Further information is requested           |
| `wontfix`          | This will not be worked on                 |

### Labels de área e forma do Keen Platypus

| Label           | Descrição                                                                |
| -----           | ---------                                                                |
| `r&d`           | Research, radar or spike: the deliverable is knowledge, not product code |
| `plans`         | Deliverable is a plan or roadmap under docs/plans                        |
| `roadmap`       | Roadmap-level item                                                       |
| `code-security` | Epic #225: the code-security mission                                     |
| `security`      | Security finding, hardening or supply-chain work                         |
| `harness`       | Agent harness, ACP and the model-access boundary                         |
| `tui`           | Terminal UI                                                              |
| `ci-cd`         | CI, local gates, build and release tooling                               |
| `discussion`    | Async discussion thread (AIIDCOBPP chat)                                 |
| `epic`          | Epic or umbrella issue                                                   |
| `adr`           | Architecture decision record work                                        |
| `lynx`          | Latent Lynx retrieval integration and the Quati-Lynx-KP pipe             |

## Como escolher type e labels

1. **Escolha o type primeiro** usando a tabela em [Types de issue no GitHub](#types-de-issue-no-github).
1. **Inclua ao menos um label de área ou forma** da tabela Keen Platypus (ou `documentation` quando o entregável for documentação). Labels só de triagem (`duplicate`, `invalid`, `wontfix`) **não** satisfazem sozinhos a regra de área/forma em trabalho novo.
1. **Use defaults do GitHub quando couber:** label `bug` costuma ir com type **Bug**; `enhancement` pode permanecer em issues antigas, mas em trabalho novo prefira type **Feature** + label de área KP; `good first issue` / `help wanted` / `question` são extras opcionais.
1. **Segurança:** use type **Bug** para defeitos; adicione `security` ou `code-security` (e `ci-cd` quando a correção for só de gate).
1. **Epics:** type **Feature** ou **Task** conforme o epic rastreie capacidade vs execução; sempre `epic` e em geral um label de missão (`code-security`, `harness`, `lynx`, …).
1. **Não adivinhe no backfill em massa:** use o mapa versionado e dry-run ([#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254)).

## Regras para issues novas

- **Type é obrigatório** (Task, Feature ou Bug) antes de considerar a issue triada.
- **Ao menos um label de área ou forma** da tabela KP acima, ou `documentation` quando o produto do trabalho for documentação.
- **Título e corpo** permanecem em inglês para leitura entre agentes, salvo pedido explícito do operador em outro idioma na thread.
- **Palavras-chave de fechamento** em commits/PRs seguem `AGENTS.md` (leia a thread inteira da issue antes de `Closes` / `Fixes`).

## Issues de plano e ADR

Issues cujo entregável está em `docs/plans/` ou `docs/adr/`:

- **Type:** em geral **Task** (trabalho delimitado de doc/plano/ADR); **Feature** só quando rastrear capacidade ainda não fatiada em termos de roadmap.
- **Labels (par obrigatório):** `documentation` **mais** `plans` **ou** `adr` (`adr` para trabalho no índice de ADRs, `plans` para PLANS_TODO / hub / docs de sprint).
- **Não** espere `PLAN_*.pt_BR.md` nem corpo de ADR traduzido — planos e ADRs permanecem somente em inglês conforme [ADR-0011](adr/ADR-0011-documentation-policy-bilingual.md).

## Inventário verificado

As contagens abaixo foram derivadas com busca no GitHub em 2026-09-26 (`repo:DataBoar/keen-platypus type:<Task|Feature|Bug>`). [V]

| Métrica                         | Contagem |
| -------                         | -------- |
| Issues (abertas + fechadas)     | 152      |
| Type **Task**                   | 60       |
| Type **Feature**                | 70       |
| Type **Bug**                    | 22       |
| Labels definidos no repositório | 21       |

Reexecute a busca antes de citar estes números em outros docs; a aplicação do mapa em #254 pode mudar a distribuição de labels sem mudar os totais por type.
