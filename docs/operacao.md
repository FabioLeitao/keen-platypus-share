# Modo de operação
Modo: supervisionado
Desde: 2026-11-11
Decidido por: operador (briefing dos PMs por repo, 2026-11-11)
Duelo: nenhum
Dev externo: opencode (plano B: pi), só para a 5.10 (#472), a 5.14 (#477), a 5.15 (#480), a 5.17 (#488) e a 5.18 (#489), todas na mesma PR de épico (#483); decidido pelo operador em 2026-11-18 e ampliado em 2026-11-20, direto no chat ("Vai, pode ser o opencode"). Ampliado de novo em 2026-11-20, direto no chat ("vai" e "depois siga a ordem sugeria"), para a 5.20 (#492, S1 a S6), numa PR de épico própria, um ponto por passo. Modelo: sempre o **Auto** do FreeLLMAPI (o rotador absorve a franquia estourada); fixar modelo só como exceção, depois de o Auto falhar com resultado conferido, registrada no evento. Operar pelas skills `operar-opencode` e `operar-pi`, na TUI no herdr (split), nunca em modo headless. Segunda opinião só leitura: o Hermes como `adversarial-senior` (wrapper `hermes-review-pr`), sobre a PR inteira e depois do push, antes do revisor-senior; gate no SHA exato; uma PR por épico. As tarefas dele levam o rótulo `dev-externo`. Ampliado em 2026-11-25, direto no chat ("poderia usar o opencode nas próximas missões de dev?"): o opencode passa a ser o dev das próximas missões de dev do KP, com o FreeLLMAPI local `localhost/freellmapi:up-7c9a3805.databoar-60b09c97.m1.1-blockcause` (patches nossos, antes da PR ao upstream), em `127.0.0.1:3001`, sempre no Auto. A forma da tarefa continua: 1 a 2 arquivos e 1 método por missão; o que passar disso fica com o `backend-dev-senior`.
Segurança: modo=ativo
Paradas adiadas: ver "Decisões pendentes do operador" abaixo; nenhuma delas bloqueia o fluxo.

Neste modo quem mescla é o operador. O PM coordena e para em cada PR pronto. Push e abertura de
PR seguem a ordem explícita do operador (regra do briefing: "só o operador mescla; push e PR só
com o vai dele"). Gate do repo: `./scripts/check-all.sh` inteiro verde no SHA exato antes de qualquer push (`--fast` é só para iterar).

## Regras locais do PM neste repo

- Revisão em duas fases (ADR-2.30.1-2 e 2.30.1-5 do projectAgents), em risco padrão ou alto e nos PRs do QA:
  cyber, depois o Hermes como adversarial, depois o `revisor-cego` e por fim o `revisor-senior`. O parecer cego
  fica em `.claude/revisao-cega/` (fora do git). Trilha rápida e risco baixo não têm a fase cega.
- Um clone só, sem worktree (ordem do operador, 2026-11-12): o trabalho do PM vive em branches
  do clone `~/Projects/dev/keen-platypus`, a partir do `origin/main`. Fica só o worktree
  `kp-wt-main-20261109`, de que o wrapper `kp-review-phased` depende. Nunca `reset --hard`, nunca
  apagar branch ou stash sem ordem do operador.
- Nunca PR em rascunho. Antes de empurrar: `scripts/check-all.sh` inteiro com saída 0 no SHA exato
  (copiar `CHECK_ALL_EXIT=0` para o corpo da PR) e o "vai" do operador. Se algum dia aparecer um check de
  atestação, o PM lê o gate dele e pede o selo pelo `pedir-selo`; nunca roda `attest-kombi` nem lê chave.
- Uma PR epic por tema (o custo de CI é por PR, não por tamanho de diff), commits separados por
  assunto. `Closes #N`, um por linha, só quando a PR de fato fecha a issue; senão `Refs` com a
  linha `Why not Closes:`.
- O KP não tem check de atestação SSHSIG (conferido na #455: nenhum workflow nem script do repo o
  implementa, e a PR não mostra esse check). O `attest-kombi` e o `pedir-selo` valem para o
  `data-boar`. Mudança em workflow ou script de gate pede o `check-all.sh` inteiro e a revisão, não selo.
- Estratégia, não só tática (ordem do operador, 2026-11-24): antes de cada épica, o PM confere o
  tamanho e o histórico dos arquivos que o desenho vai tocar (`wc -l` e `git log --oneline -- <arquivo> | wc -l`).
  Código novo vai para uma unit nova; o arquivo grande só recebe as chamadas. Arquivo grande ou que só
  cresce vira refatoração ANTES da feature, ou pergunta ao operador. Motivo: o
  `fpc/common/kpreviewphased.pas` chegou a 8.719 linhas em 82 commits sem ninguém pedir a quebra (5.29, #505).
  O limite por unit e o formato da exceção saem da ADR da 5.29 e valem também no projectAgents ([2.36]).
- Este repo é privado: nada daqui vai para repo, issue ou site públicos.

## Decisões pendentes do operador

| # | Decisão | Onde está registrada |
|---|---------|----------------------|
| P1 (decidida em 2026-11-12) | A seção "PR batching" do `AGENTS.md` e o ponteiro no `ADR-0003` entram na PR de governança (#455, branch `epic/ci-governance-bats-parallel`). O `.mdc` da `feat/180` foi descartado: a #184 o reescreveu no `main`. A branch `feat/180-kp-otel-rust` segue preservada até o operador mandar apagar. | esta tabela |
| P2 | Rótulos `security` e `code-security` nas issues #447 e #448 (hoje sem rótulo). | esta tabela |
| P3 | Remoção das branches locais com upstream `gone`, dos worktrees `kp-wt-*` superados e do stash/pre-push do clone principal (gate de comando destrutivo recusa o PM; comandos exatos entregues ao operador). | relatório de 2026-11-11 |
| D1, D2, D4, D6, D7 | Decisões abertas da #225: container limpo (#229), 6 upstreams do corpus (#231), ADR-0016 (#241), provedor padrão para repo privado (#240), ordem de forges (#243). | comentários da #225 de 2026-10-10 |
