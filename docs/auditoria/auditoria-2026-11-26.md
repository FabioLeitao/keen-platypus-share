# Auditoria do keen-platypus — 2026-11-26

## Resumo
- 58 tarefas com eventos; 24 com violação. Sem violação nova desde 25/nov. A 5.41 (#522) entrou sem violação e não conta como fluxo de dev, porque foi feita na epic do PM por ordem do operador.
- O #521 foi mesclado com a 5.38 (#518) e a 5.41 (#522). O CI passou com 18 checks verdes; a suíte bats levou 255 s, dentro do teto de 360 s.
- **A 5.38 continua com violação:** `tarefa-iniciada` antes de `pronta-para-dev`. Foi o fluxo direto de fix forward, sem o registro da liberação.
- Custo desde 18/nov, só desta máquina: **US$ 352,32**, US$ 9,65 a mais que em 25/nov. Quase todo o acréscimo é do PM; a 5.38 do opencode custou perto de zero ao Claude.

## Custo
| Agente             | US$   | Δ desde 25/nov |
| ---                | ---   | ---            |
| project-manager    | 184,9 | +9,6           |
| backend-dev-senior | 119,4 | 0              |
| revisor-senior     | 19,7  | 0              |
| arquiteto-senior   | 19,3  | 0              |
| qa-senior          | 5,0   | 0              |
| cyber-senior       | 2,6   | 0              |

| Modelo     | US$   |
| ---        | ---   |
| opus-5-5   | 226,3 |
| sonnet-5-5 | 125,1 |
| haiku-5-5  | 0,9   |

## Leitura
- Desde a ordem do operador ("externo primeiro"), o único gasto Claude novo é a coordenação do PM. Toda a implementação e a revisão foram para o opencode, pelo free tier.
- O custo do PM vem do contexto longo: a sessão passou de 317 mil tokens sem compactar, porque a compactação automática não está configurada nesta máquina.
- O codex, pago, foi aberto sem necessidade. O prompt não rodou, e o gasto não foi medido.

## Recomendações
1. Fechar cada rodada com `/clear`, ou configurar a compactação automática do PM; ver o README, "Compactação do project-manager".
1. Registrar `pronta-para-dev`, ou um `coordenacao` citando o fix forward, antes de mandar o executor.
1. Seguir a ordem dos harnesses: primeiro o free tier; depois os pagos, nesta ordem: Cursor, codex, agy, grok e Claude.
1. Criar a tarefa do CR solto no `SplitDiffByFile` (`kpphaseddiff.pas:59-95`).
