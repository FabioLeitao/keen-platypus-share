# Custos do projeto

Histórico de custo das rodadas do project-manager, para a auditoria interna. Os valores saem de
`python3 ~/.claude/skills/auditar-projeto/scripts/custos.py --desde <início-UTC>` e são estimativas
pelos preços da API: o custo registrado é o anotado pelo Claude Code e inclui o classificador, os
resumos de contexto e os modelos sem preço na tabela. Cada rodada também tem um evento `custo`
na issue `[registro] Eventos do projeto` (#450).

## Resumo

| Rodada | Início (UTC) | Total (US$) | Mesclado na rodada |
|---|---|---|---|
| 1 | 2026-11-12T05:40 | 8,85 | nada (2 PRs locais, aguardam o "vai") |
| 2 | 2026-11-12T16:13 | 32,95 | nada (PR #458 aberta, aguarda o merge do operador) |
| **Acumulado** | | **41,80** | |

## Rodada 1, desde 2026-11-12T05:40

Medido às 15:59 UTC: **US$ 8,85**, 127 chamadas, 280 tokens de entrada, 1,05 M de escrita e
22,8 M de leitura de cache, 144,6 mil de saída.

| Agente | Modelo | US$ |
|---|---|---|
| project-manager | sonnet-5-5 | 8,78 |
| sessão sem agente (classificador) | haiku-5-5 | 0,07 |

| Tarefa | US$ |
|---|---|
| coordenação | 8,78 |
| sem tarefa identificada | 0,07 |

**Entregas:** duas branches locais, nada empurrado. PR 1 (`epic/code-security-privacy-receipt`):
recibo de privacidade e bump de `rustls`, `rustls-webpki`, `tokio` e `webpki-roots`, com
`CHECK_ALL_EXIT=0` em `8a554670`. PR 2 (`epic/ci-governance-bats-parallel`): docs do PM,
`AGENTS.md`, `ADR-0003`, bats em paralelo e verificação de que o bats rodou.

**O que chamou a atenção:**

- A premissa da ordem estava errada: quase tudo que parecia "só local" já estava no GitHub
  (`git cherry` mente depois de merge com outro SHA).
- Dois `check-all.sh` inteiros (47 min e 29 min) foram gastos antes de achar as causas do vermelho:
  banco do grype ausente, Go local antigo para o `govulncheck`, o `rustls` vulnerável na base e o
  `ci-parity` acima do teto. A medição do bats com carga baixa custou menos que esses runs.
- O estágio de bats do `check-all.sh` passou vazio por causa de um stub `exit 0` em `~/bin/bats`;
  ficou provado só depois de ler `0s wall time` nos logs.
- O perfil de energia do host estava em `power-saver` e quase dobrou o tempo do bats (310 s contra
  181 s). Com `performance` e o bats em paralelo, a suíte leva 93 s.

## Rodada 2, desde 2026-11-12T16:13

Medido às 03:00 UTC de 13/nov: **US$ 32,95** (estimativa pelos preços da API).

| Agente | US$ |
|---|---|
| project-manager | 11,49 |
| arquiteto-senior | 7,09 |
| backend-dev-senior | 7,08 |
| revisor-senior | 4,92 |
| qa-senior | 2,29 |
| sessão sem agente | 0,09 |

Por tarefa: coordenação 11,49 · sem tarefa identificada 7,33 · 2.1 5,97 · 2.2 4,45 · 2.3 3,71.

Entregas: épica kp-striker fail-closed (2.1–2.3), uma rodada de `corrigir` (B1/B2) e a PR #458 aberta
com `CHECK_ALL_EXIT=0` em `cbc21cc8`. O que chamou a atenção: o revisor custou US$ 4,92; o primeiro
push falhou por SIGPIPE e custou um segundo `check-all.sh` inteiro, porque a pasta untracked de memória
do revisor sujava a árvore e impedia o carimbo do pre-push. Uso caro único da épica: Bugbot na #458.

