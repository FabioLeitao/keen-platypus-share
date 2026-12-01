# keen-platypus: visão do projeto

Atualizado em 2026-11-18 pelo project-manager, para a reunião das 11h. É um retrato do que já está
decidido e registrado: `docs/plano.md` (execução do PM), `docs/plans/PLANS_TODO.md` (fonte única dos
planos), os milestones e as issues no GitHub. Nenhuma data de entrega foi inventada: os milestones não
têm data de vencimento no GitHub, então a linha do tempo mostra a **ordem** e o **estado**, não prazo.

## O que é

O KP (keen-platypus) é a plataforma de revisão e segurança de código do Data Boar, agnóstica de
harness: define missão, evidência e doutrina, e o harness (hoje o `zero`, via ACP) fornece sessão,
modelo e capacidades. Três missões convergem num formato de achado comum (`kp-finding.v1`): recon,
revisão de código e teste profundo. A primeira entrega pública, **v0.1.0**, é deliberadamente estreita
e honesta: recon + revisão de código, com o teste profundo opt-in (#314).

## Marcos (milestones no GitHub)

| Marco | Entregável | Feitas | Abertas | Avanço |
|---|---|---:|---:|---:|
| M0 · Foundation | instalação portátil, binário fail-closed, recibo e schema de achados | 1 | 2 | 33% |
| M1 · Deterministic pre-PR MVP | inventário, adaptadores, `--base`, baseline, adaptador de privacidade do Data Boar | 3 | 3 | 50% |
| M2 · Measurement | benchmark agnóstico, taxa de escape | 0 | 2 | 0% |
| M3 · Opt-in judgment | máquina de estados de candidatos, política de egress, camadas de instrução | 0 | 4 | 0% |
| M4 · Continuous surfaces | superfícies contínuas | 0 | 2 | 0% |
| M5 · Product readiness | prontidão de produto | 0 | 2 | 0% |
| v0.1.0 | primeira release (recon + revisão de código) | 0 | 2 | 0% |

Total aberto no repositório: 30 issues. Painel dos planos (`PLANS_TODO.md`): 54 itens, 11 feitos e 43
incompletos (H0: 9 de 11; H1: 2 de 23; H2: 0 de 4; H3: 0 de 16).

## Linha do tempo dos entregáveis (ordem e estado)

```
ENTREGUE ───────────────────────────────────────────────►  EM CURSO ─► PRÓXIMO ─► DEPOIS
H0  porta do bash, Go port, taxonomia, SBOM duplo, man pages,    PR de      M1 fecha   M2, M3,
    superfície .cursor, deep-test white-box                      correções  (#235 etc) M4, M5,
Nov/2026 (rodadas 1 a 6): 7 PRs mescladas pelo operador          5.10–5.13  v0.1.0     licença
```

### Entregue em novembro de 2026 (mescladas pelo operador)

| PR | Conteúdo |
|---|---|
| #453 | recibo de privacidade (`CoverageReason`) e bump de `rustls`/`tokio` |
| #455 | governança de CI: bats em paralelo, regra de PRs em lote, macOS 15 |
| #458 | `kp-striker` fail-closed (2.1 a 2.3) |
| #460 | bump `quinn-proto` e `quinn-udp` (OSV do `main` verde) |
| #462 | testes deixam de vazar diretórios `kp-*` no temporário |
| #470 | suíte bats num `TMPDIR` próprio com detector de sobras; `kp-doctor`, `kp-health` e `kp-harness-setup` agnósticos de harness |
| #474 | relatório do `kp-review-phased` (pulados, UTF-8), modelo que respondeu cada chamada e o `auto` como família própria, código da linha no decisor |

### Em curso: PR de correções (branch local `epic/kp-review-hardening`, sem push)

| Tarefa | Issue | Estado |
|---|---|---|
| 5.12 egress do `auto` falha fechado sem a tabela de famílias (segurança) | #475 | implementada, aceitação passando |
| 5.13 sugestões da revisão da #474 | #476 | implementada |
| 5.11 `DurationMissing` e a checagem ligada ao trecho de código | #473 | implementada |
| 5.10 pin do zero em 0.13.0, patches do fork documentados, matriz de validação | #472 | só iniciada |

Falta o `check-all.sh` inteiro no SHA exato, o "vai" do operador, a revisão de segurança e a revisão
de código. O merge é do operador.

### Próximo

- Fechar o M1: adaptador de privacidade do Data Boar (#235), relatórios e integração, baseline.
- Dogfood KP × Data Boar (#440), depois da política de egress (#240).
- 5.14: validar o zero 0.14.0 antes de qualquer mudança de pin (#477).
- 2.4 (#457): `ResolveRedactBin` e `RepoRoot(argv0)` em `kp-vuln-scan` e `kp-template-scan`, ligada à política de egress.

### Depois

M2 medição (#237, #238), M3 julgamento opt-in (#239 a #242), M4 e M5, e a release v0.1.0 (#314).
Bloqueadas por fora: licença JWT (#255) e a conformidade de harness H2/H3 (#251).

## Decisões que estão com o operador

- Ratificar a ADR-0019 (família do `auto` e egress) e a ADR-0020 (código da linha no decisor): ambas **Proposed**.
- Liberar a 5.14 (zero 0.14.0) e rodar o `kp-share-sync` depois do merge do pin.
- Cobertura do cyber-senior: nas duas últimas PRs ficou `inconclusivo` por arquivos fora do limite do cano
  (24 e, depois de subir para 80, 4 de 53 ainda fora); o motivo dos 4 é do repositório do framework.
- Itens antigos: ADR das decisões da 2.1 a 2.3, rótulos `security` em #447/#448, apagar branches entregues e o `stash@{0}`.

## Custo e ritmo

Seis rodadas medidas, US$ 165,97 acumulados (estimativa pelos preços da API; a rodada 6 custou US$ 79,49,
a mais cara, por duas PRs de épico com sete tarefas). O fluxo de cada tarefa é: desenho do arquiteto,
testes de aceitação do QA, implementação com TDD, revisão de segurança e de código, merge pelo operador.
Uma PR por épico, sempre pronta (nunca rascunho) e só depois do `check-all` inteiro com saída 0 no SHA exato.
