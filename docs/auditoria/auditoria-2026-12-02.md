# Auditoria do keen-platypus — 2026-12-02

## Resumo
- 64 tarefas com eventos; 26 com violação (eram 24 em 26/nov). Duas novas: 5.44 e 5.22, ambas conferidas abaixo.
- Principal gargalo: os gates em série. `check-all` completo ≈ 1113 s, pré-voo do Buildbot 30 a 38 min, e o gancho pre-push `--fast` ≈ 900 s derrubou o envio da 5.44 duas vezes (saída 141). A cyber-senior sai `inconclusivo · budget_exhausted` de forma recorrente (3 rodadas seguidas no `outcome.chronic`).
- Custo desde 18/nov, só desta máquina: **US$ 438,19** (era US$ 352,32 em 26/nov; +US$ 85,87). Desde o início: US$ 621,26 estimado, US$ 636,10 registrado pelo Claude Code.
- Modo supervisionado: o operador mesclou o #531 (5.44) sem violação de merge.

## Violações novas (conferidas)
| Tarefa | Alerta do script | Conferência |
| --- | --- | --- |
| 5.44 (#530) | sem PR de testes de aceitação | Verdadeiro, mas por decisão: os testes do QA (`13e23d16`, `44d4b1c1`) entraram no mesmo PR #531, em vez de PR próprio, para cumprir a regra "uma PR por épico" (ordem do operador, 16/set). Registrar como exceção do fluxo, não como falha. |
| 5.22 (#496) | sem PR de testes de aceitação | Falso positivo: o desenho diz "aceitação do QA: não se aplica" (critérios operacionais C1–C4), mas está no branch `docs/desenho-5.22`, fora do `main`, e o script só lê o `main`. Some quando a PR da 5.22 entrar. |

As violações antigas (17 "sem PR de testes", 9 "iniciada antes de pronta-para-dev", 7 "liberada sem desenho-pronto", eventos de tipo fora da tabela) são do fluxo antigo e não mudaram.

## Linha do tempo das tarefas recentes
| Tarefa | Etapas | Quem | Estado |
| --- | --- | --- | --- |
| 5.44 | desenho-pronto, desenho-revisado, testes-prontos (01/dez) → pronta-para-dev → iniciada → entregue → revisão (ressalvas) → merge do operador | arquiteto, QA, PM, backend-dev, revisor | fechada; follow-up #532 |
| 5.22 | desenho-pronto (01/dez) → pronta-para-dev e iniciada (02/dez) | arquiteto, PM, backend-dev | **sem PR**: `check-all` caiu 2× em `tests/bats/kp_issue_triage.bats:194` (instável sob carga); teto de 2 tentativas atingido, aguarda ordem do operador |
| 5.36 | em desenho (medição do Estágio 1) | arquiteto | aberta |

## Custo (desde 18/nov)
| Agente | US$ |
| --- | --- |
| project-manager | 205,55 |
| backend-dev-senior | 136,00 |
| arquiteto-senior | 37,68 |
| sessão sem agente | 23,48 |
| revisor-senior | 23,23 |
| qa-senior | 8,31 |
| cyber-senior | 2,80 |
| Explore | 1,14 |

| Modelo | US$ |
| --- | --- |
| opus-5-5 | 276,21 |
| sonnet-5-5 | 160,39 |
| haiku-5-5 | 1,59 |

Por tarefa (maiores): coordenação 205,55; sem tarefa identificada 47,15; 5.36 37,67; 5.29 33,91; 5.44 23,41; 5.28 18,64; 5.27 18,56.

O que pesa: leitura de cache (1,8 bilhão de tokens no total) indica sessões longas do PM e do dev relendo contexto inteiro. O PM é 47% do custo. Agentes fora do modelo do frontmatter: `backend-dev-senior` aparece em haiku, opus e sonnet, `project-manager` em opus e sonnet; confere com o roteamento por risco da skill `coordenar-fluxo`.

## Recomendações
1. **Gancho pre-push de 15 min**: o envio da 5.44 falhou 2× (saída 141). Proposta para o operador: o gancho passar a exigir o carimbo e sair rápido, ou o `.bak` do PM nunca sujar a árvore. Ver a página de procedimento no ai-memory.
2. **cyber-senior inconclusiva**: medição de 02/dez indica o Estágio 1 consumindo ~225 de 240 s do orçamento (inferência, não cronometrado). Resolver na 5.36 (#515). Subir prazo ou teto da sonda é decisão do operador.
3. **Instabilidade `kp_issue_triage.bats:194`**: achar a causa raiz antes de uma nova rodada do `check-all` da 5.22. Pode ter a mesma raiz da 5.36.
4. **Script de auditoria**: ler também o desenho do branch do épico, ou aceitar "aceitação: não se aplica" vindo do evento `desenho-pronto`, para não acusar falso positivo como o da 5.22. É defeito do framework; vai ao operador, não corrijo.
5. **`ci_local.py --commit`** deixa binários sem rastreio na raiz e falha nos jobs com `sudo`; defeito do framework, vai ao operador.
6. **`merge-green --pm`**: só serve ao KP depois de ajustado (`mg_pm_check.py` exige `Modo: autonomo` e um `scripts/gate_change_tripwire.py` que o KP não tem).
