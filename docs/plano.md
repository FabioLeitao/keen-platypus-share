# Plano do projeto — keen-platypus (visão do PM)

Fonte de verdade do plano do produto: `docs/plans/PLANS_TODO.md` (status), `docs/plans/PLANS_HUB.md`
(índice dos `PLAN_*.md`) e `docs/plans/ARCHITECTURE_KP_THREE_MISSIONS.md`. Este arquivo não duplica
esses documentos: é o espelho do PM, com os épicos em andamento, a ligação entre issues e PRs e o
que depende de decisão do operador. Última atualização: 2026-11-14.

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
| 5.1 | Bump `quinn-proto` 0.11.19 e `quinn-udp` 0.5.16 nos 3 `Cargo.lock` e no SBOM: o gate OSV do `check-all.sh` falha no `main` por RUSTSEC-2026-0523/0524/0538 (publicados depois do merge da #458) | backend (ci-cd) | #459 | PR única com 3 commits de docs do PM (memória do revisor, custos da rodada 2, plano pós-#458); branch `epic/osv-quinn-bump` | liberada em 2026-11-14 pelo "Vai" do operador (13:14 UTC); trilha rápida (só lockfile e SBOM, sem desenho nem testes do QA); falta implementar, `check-all.sh` inteiro no SHA final e a PR |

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
