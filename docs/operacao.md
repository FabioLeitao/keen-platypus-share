# Modo de operação
Modo: supervisionado
Desde: 2026-11-11
Decidido por: operador (briefing dos PMs por repo, 2026-11-11)
Duelo: nenhum
Dev externo: nenhum
Segurança: modo=ativo
Paradas adiadas: ver "Decisões pendentes do operador" abaixo; nenhuma delas bloqueia o fluxo.

Neste modo quem mescla é o operador. O PM coordena e para em cada PR pronto. Push e abertura de
PR seguem a ordem explícita do operador (regra do briefing: "só o operador mescla; push e PR só
com o vai dele"). Gate do repo: `./scripts/check-all.sh --fast` verde antes de qualquer push.

## Regras locais do PM neste repo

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
- Este repo é privado: nada daqui vai para repo, issue ou site públicos.

## Decisões pendentes do operador

| # | Decisão | Onde está registrada |
|---|---------|----------------------|
| P1 (decidida em 2026-11-12) | A seção "PR batching" do `AGENTS.md` e o ponteiro no `ADR-0003` entram na PR de governança (#455, branch `epic/ci-governance-bats-parallel`). O `.mdc` da `feat/180` foi descartado: a #184 o reescreveu no `main`. A branch `feat/180-kp-otel-rust` segue preservada até o operador mandar apagar. | esta tabela |
| P2 | Rótulos `security` e `code-security` nas issues #447 e #448 (hoje sem rótulo). | esta tabela |
| P3 | Remoção das branches locais com upstream `gone`, dos worktrees `kp-wt-*` superados e do stash/pre-push do clone principal (gate de comando destrutivo recusa o PM; comandos exatos entregues ao operador). | relatório de 2026-11-11 |
| D1, D2, D4, D6, D7 | Decisões abertas da #225: container limpo (#229), 6 upstreams do corpus (#231), ADR-0016 (#241), provedor padrão para repo privado (#240), ordem de forges (#243). | comentários da #225 de 2026-10-10 |
