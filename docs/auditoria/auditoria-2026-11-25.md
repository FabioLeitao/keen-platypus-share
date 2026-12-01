# Auditoria do keen-platypus — 2026-11-25

## Resumo
- 57 tarefas com eventos; 24 com violação apontada pelo `eventos.py`.
- Violação dominante (épicas 5.24–5.38): `tarefa-iniciada` antes de `pronta-para-dev` — o fluxo fix-forward do operador (sem desenho/QA formais) atropelou a liberação. É desvio declarado nas PRs, mas fica sem registro de liberação.
- Tarefas antigas 5.7–5.20: liberadas sem `desenho-pronto` e sem PR de testes (fluxo antigo/trilha direta).
- Custo desde 18/nov (só esta máquina): **US$ 342,67** estimado.

## Custo
| Agente             | US$   |
| ---                | ---   |
| project-manager    | 175,3 |
| backend-dev-senior | 119,4 |
| revisor-senior     | 19,7  |
| arquiteto-senior   | 19,3  |
| qa-senior          | 5,0   |
| cyber-senior       | 2,6   |

| Modelo     | US$   |
| ---        | ---   |
| opus-5-5   | 216,6 |
| sonnet-5-5 | 125,1 |
| haiku-5-5  | 0,9   |

Tarefas mais caras: 5.36 (34,9), 5.29 (33,9), 5.28 (18,6), 5.27 (18,6), 5.25 e 5.24 (12,2 cada). Coordenação do PM: 175,3 (51%).

## Leitura
- O PM sozinho é metade do custo: sessões longas relendo contexto (cache). `/clear` ao fim de cada rodada é obrigatório.
- backend-dev-senior (Opus) é o 2º maior: confirma a ordem do operador de mandar dev ao opencode. A 5.38 final saiu do opencode (Hy4 Flash Free) a custo Claude ~zero.
- 5.36/5.29 > 2× a média: épicas grandes com várias rodadas de correção.

## Recomendações
1. Registrar `pronta-para-dev` (ou `coordenacao` citando a trilha fix-forward) antes de mandar o executor, mesmo no fluxo direto.
1. Dev, desenho, QA e revisão no harness externo primeiro (já em vigor desde 25/nov); Claude só no modelo mais barato.
1. Rodadas curtas do PM e `/clear` entre elas.
