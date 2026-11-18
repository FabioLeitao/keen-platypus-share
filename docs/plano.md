# Plano do projeto — keen-platypus (visão do PM)

Fonte de verdade do plano do produto: `docs/plans/PLANS_TODO.md` (status), `docs/plans/PLANS_HUB.md`
(índice dos `PLAN_*.md`) e `docs/plans/ARCHITECTURE_KP_THREE_MISSIONS.md`. Este arquivo não duplica
esses documentos: é o espelho do PM, com os épicos em andamento, a ligação entre issues e PRs e o
que depende de decisão do operador. Última atualização: 2026-11-17 (pós-#470).

## Épicos em andamento

| ID | Épico | Área | Issues | PR | Estado |
|----|-------|------|--------|----|--------|
| 1.1 | Recibo de privacidade: o diagnóstico do adaptador do Data Boar vai para `CoverageReason` do recibo, sem caminho absoluto e dentro do `maxLength` do schema (commit `6ea288fa`, tema `code-security`, épico #225) | backend | Refs #235, #230, #225 | #453 (`8a554670`, `CHECK_ALL_EXIT=0`), mesclada em 2026-11-12 (`1da6f9d7`) | mesclada pelo operador; o job macOS ficou vermelho por causa da imagem aposentada (4.1) |
| 2.1 | `kp-striker` fail-closed: abortar quando `installRoot()` falha e recusar raiz vazia ou relativa em `locateACPHelper` e no runner de ferramentas (MEDIUM; `go/kp-striker/kp_striker.go`, `acp.go`) | backend (Go) | #447 | #458 (`cbc21cc8`, `CHECK_ALL_EXIT=0`), mesclada em 2026-11-13 (`6990597e`) | mesclada pelo operador; CI verde; a issue fechou pelo `Closes`; revisão final `ressalvas`, sem bloqueante |
| 2.2 | `kp-striker`: allowlist de flags por ferramenta no loop de recon; `--install-missing`, `--yes` e qualquer flag de escrita ou instalação nunca alcançáveis pelo modelo (MEDIUM-HIGH; adjacentes #348, #393) | backend (Go) | #448 | #458 (`cbc21cc8`, `CHECK_ALL_EXIT=0`), mesclada em 2026-11-13 (`6990597e`) | mesclada pelo operador; CI verde; a issue fechou pelo `Closes`; revisão final `ressalvas`, sem bloqueante |
| 2.3 | `kp-striker`: `LYNX_BIN` e `KP_OTEL_BIN` relativos executados a partir do CWD; exigir caminho absoluto (pedido do arquiteto ao desenhar a 2.1, conferido no código) | backend (Go) | #456 | #458 (`cbc21cc8`, `CHECK_ALL_EXIT=0`), mesclada em 2026-11-13 (`6990597e`) | mesclada pelo operador; CI verde; a issue fechou pelo `Closes`; revisão final `ressalvas`, sem bloqueante |
| 2.4 | `KP_OTEL_BIN` relativo no `pywrap/.../dispatch.py` e `KP_STRIKER_BIN` relativo no `kp-stage4`: mesma regra de caminho absoluto (pedido do arquiteto na 2.3) | backend (Python/Go) | #457 | fora da PR da épica; próxima PR do tema, ou junto se o operador mandar | aberta, sem desenho; ampliada em 2026-11-12 com `kpscan.ResolveRedactBin`/`RepoRoot(argv0)` em `kp-vuln-scan` (`vuln.go:117`) e `kp-template-scan` (`scan.go:136`, `scan.go:158`) |
| 3.1 | Dogfood do KP contra o `data-boar`, somente leitura, com livro-razão de achados e lacunas | qa / gestão | #440 | — | depende de 1.1, 2.1 e da política de egress (#240) |
| 4.1 | CI: o job `host-run native smoke (macos-14)` é cancelado pelo GitHub (`The configuration 'macos-14-arm64-us-xl' is not supported`), no `main` desde a run de 09/nov | gestão (ci-cd) | #454 | #455 | causa [V]: o GitHub aposentou a imagem macOS 14 em 2026-11-02; conserto (`macos-15`, mais teste) na #455; #455 mesclada em 2026-11-12 (`aad383c5`); `host-run native smoke (macos-15)` verde no `main` (run 43299001955) [V]; #454 fechada com a evidência |
| 5.1 | Bump `quinn-proto` 0.11.19 e `quinn-udp` 0.5.16 nos 3 `Cargo.lock` e no SBOM: o gate OSV do `check-all.sh` falha no `main` por RUSTSEC-2026-0523/0524/0538 (publicados depois do merge da #458) | backend (ci-cd) | #459 | #460 (`79ae4439`), com 4 commits de docs do PM | #459 fechada; mesclada pelo operador em 2026-11-14 (`b0f7c818`); `check-all.sh` inteiro `CHECK_ALL_EXIT=0` em `79ae4439`, CI verde, revisão `ressalvas` sem bloqueante; trilha rápida (decisão do PM) |
| 5.2 | Testes deixam diretórios `kp-*` no diretório temporário sem limpar (4,6 GB e 2.343 itens em `/tmp` após 34 execuções do `check-all`; `kp_lint_only`, `kp_pre_commit_hook`, `kp_issue_triage`, `kp_review_phased_acp`, `kp_install_private_temp`, testes FPC, `ci-parity.sh --print-path`): temporários por teste em `BATS_TEST_TMPDIR` ou com limpeza, e teste de regressão que prova que duas execuções seguidas não aumentam a contagem de `kp-*` | backend (ci-cd, testes) | #461 | uma PR do tema, junto com o commit de docs `910f7bed`; pronta, nunca rascunho | liberada em 2026-11-15 por ordem do operador ("VAI na #461"), sem desenho do arquiteto (critérios de aceite na issue); #461 fechada; PR #462 mesclada pelo operador em 2026-11-16 (`5d1ef51b`); `check-all.sh` inteiro `CHECK_ALL_EXIT=0` em `98466e19`, CI 17 de 17 verde, revisão `ressalvas` sem bloqueante |
| 5.3 | Detector de temporários da suíte bats inteira (qualquer nome, com exceção dos caminhos fixos) e `BATS_TMPDIR` sem efeito em `scripts/run-kp-tests.sh:29` (o bats 1.11 sobrescreve com `${TMPDIR:-/tmp}`) | backend (ci-cd, testes) | #463 | PR B = #470, MESCLADA em 2026-11-17 14:11 UTC (`7a25e8a`) | sugestões 3 e 4 da revisão da #462; decidida em 2026-11-16 (operador delegou ao PM): `TMPDIR` próprio da execução para a suíte inteira, detector de qualquer nome que falha listando o que sobrou, sem exceções que escondam vazamento; sem desenho (critérios na issue) |
| 5.4 | `kp-review-phased`: relatório com arquivos pulados e alegações cortadas, `skipped_by_cap` corrigido e `--json-out` em UTF-8 válido | backend (harness) | #464 | PR A (com a 5.5; leva os commits de docs do PM) | criada em 2026-11-16 por "vai" do operador (achados da comparação na #462 e pedidos do PM do `data-boar`); liberada para desenho do arquiteto em 2026-11-16 |
| 5.5 | `kp-review-phased`: modelo que respondeu cada chamada e família do `freellmapi-auto` na segunda opinião | backend (harness) | #465 | PR A (com a 5.4) | criada em 2026-11-16 por "vai" do operador; decisão do operador: `auto` é família própria, distinta de GPT (diversidade intencional), e o relatório grava o modelo que respondeu cada chamada; base de verdade rotulada (#397) continua exigida para trocar modelo por etapa |
| 5.6 | `kp-review-phased`: o código da linha alegada não chega ao `validate`/`refute`/`second_opinion` no ACP (sem `fork`, o prompt só diz "use suas ferramentas de leitura"); alegações óbvias, como uma SQLi plantada, ficam `unverified` | backend (harness) | #466 | PR A (com 5.4 e 5.5) | achado em 2026-11-16 na medição do cyber-senior (caso reproduzível: `unverified` com checkout, `confirmed` com `--diff-only`); sem desenho ainda; medir modelo só depois |
| 5.7 | `kp-doctor`: sondas do harness agnósticas (`KP_HARNESS_CMD`, sonda de ACP sem chamar modelo) e regra de versão só para harness conhecido (zero >= 0.10.0, PRs #1106 e #1137 na tag `v0.10.0`; sufixo legado como alternativa; harness desconhecido vira INFO) | backend (harness) | #467 | PR B = #470, MESCLADA em 2026-11-17 14:11 UTC (`7a25e8a`) | ordem do operador em 2026-11-16; critérios na issue, sem desenho (como a 5.2) |
| 5.8 | `kp-health` e `kp-harness-setup` agnósticos de harness (`KP_HARNESS_CMD`, `HarnessIsZero`; sem `zero` fixo) | backend (harness) | #469 | PR B = #470, MESCLADA em 2026-11-17 14:11 UTC (`7a25e8a`) | achado do dev na 5.7; critérios na issue, sem desenho (como a 5.2); achados só listados: `kpinstall.pas:589`, `kpdoctor.pas:314`, `go/kp-acp/server.go:89` |
| 5.9 | Sugestões da revisão da #470: detector sem `mktemp` (`kp-tmp-hygiene.sh:34`), "é o zero?" em dois lugares (`kpdoctor.pas`, `kpharnessinvoke.pas`), `exec` fixo em `kphealth.pas:801` e pré-release (`0.10.0-rc1`) aceita como final | backend (harness, testes) | #471 | PR A (com a 5.4 a 5.6) | ordem do operador em 2026-11-17 ("PR A, com as linhas 5.9 e 5.10 do plano"); sem desenho (ajustes pequenos); `test:` antes do `fix:` |
| 5.10 | Pin do zero em `kpinstall.pas:22` (0.8.0) abaixo do mínimo do `kp-doctor` (0.10.0) e texto antes do JSON em `kp-health --json --install-missing` | backend (harness) | #472 | PR A ou a próxima de épico | pedido de tarefa do revisor na #470; **parada: o operador ainda não decidiu o pin; não mexer na versão do harness antes da confirmação dele** (2026-11-17) |

Notas:

- A 1.1 não fecha #235, #230 nem #225: os critérios de pronto dessas issues continuam abertos.
- A 2.1 e a 2.2 são uma PR epic só (mesmo arquivo, mesmo tema de segurança; decidido em 2026-11-12 antes de abrir qualquer uma), com um commit por assunto e
  testes de tabela com flags injetadas para as quatro ferramentas e um teste com `KP_REPO_ROOT`
  ausente num diretório temporário com um `go/kp-acp/kp-acp` falso.
- Os IDs `[x.y]` são do plano do PM. As issues #447 (2.1) e #448 (2.2) receberam o ID no título em 2026-11-12.

## Achados de base para a persona `seguranca-senior` (verificados no código)

- `kp-recon` e `kp-vuln-scan` aceitam um único alvo (`ValidateSingleTarget`; sem CIDR, curinga ou
  lista). Servir de base determinística para vários alvos exige um orquestrador que os chame em
  laço, ainda inexistente.
- As fases 1 e 2 do `kp-striker`: a fase 1 "já funciona; falta validação ao vivo"
  (`PLAN_KP_NATIVE_DAST.md`, §5); não há registro de validação do julgamento da fase 2.
- `stubPhase0Tier0` ainda é stub (ponto de integração com o Sage/Remora).

## Fora do escopo do PM por enquanto

As demais issues abertas (cerca de 130) seguem a triagem do `PLANS_TODO.md`. O PM só reordena
mediante ordem do operador.
