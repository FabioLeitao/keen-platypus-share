# Inventário de confinamento

**English:** [CONFINEMENT.md](CONFINEMENT.md)

Medido neste commit com `git grep` em `go/`, só arquivos de produção
(acerto em `*_test.go` não vira linha). O commit seguinte muda as linhas que ele corrige.

## Como foi medido

```bash
git grep -n -E 'exec\.Command\("(git|gh)"' -- go ':!*_test.go'
git grep -n 'EvalSymlinks' -- go ':!*_test.go'
git grep -n 'no-ext-diff' -- go ':!*_test.go'
```

## Tabela

| arquivo:linha | o que faz | guardado hoje | teste |
| --- | --- | --- | --- |
| `go/kpgit/git.go:21` | roda `git` pelo nome, com `-C` no alvo | sim: caminho absoluto fora do alvo | `TestTrustedToolRejectsBinaryInsideRoot` |
| `go/kpgit/git.go:116` | `git diff --no-ext-diff --no-textconv` de um caminho | sim, nesse diff | `go/kpgit` |
| `go/kpgit/read_at_ref.go:87` | `git cat-file` pelo nome | sim: caminho absoluto fora do alvo | testes de leitura de blob |
| `go/kpreview/diff_grounding.go:46` | `git diff --name-status` pelo nome | sim: flags e caminho absoluto | testes do diff prep |
| `go/kpreview/diff_grounding.go:64` | `git diff -U0` pelo nome, com as duas flags | sim: flags e caminho absoluto | testes de linha adicionada |
| `go/kpreview/diff_grounding.go:281` | `git rev-list` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/diff_grounding.go:297` | `git rev-parse` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/diff_grounding.go:390` | `git ls-files` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/review_grounding.go:197` | `git rev-parse --is-inside-work-tree` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/review_grounding.go:205` | `git remote` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/review_grounding.go:213` | `git rev-parse HEAD` pelo nome | sim: caminho absoluto fora do alvo | testes de grounding |
| `go/kpreview/review_grounding.go:221` | `gh pr view` pelo nome | sim: caminho absoluto fora do alvo | nenhum para um `gh` dentro do alvo |
| `go/kp-code-security/snapshot.go:49` | `git rev-parse` pelo nome | sim: caminho absoluto fora do alvo | testes de snapshot |
| `go/kp-code-security/snapshot.go:57` | `git remote` pelo nome | sim: caminho absoluto fora do alvo | testes de snapshot |
| `go/kp-code-security/proposals.go:146` | `git cat-file` pelo nome | sim: caminho absoluto fora do alvo | testes de proposta |
| `go/kp-inventory/scanscope.go:162` | `git` pelo nome, com `-C` | sim: caminho absoluto fora do alvo | testes de escopo |
| `go/kp-publish/publish.go:229` | `gh` por caminho absoluto fora do cwd; allowlist de repositório | sim: caminho absoluto fora do cwd | `TestPublishGHRefusesBinaryInCwd` |
| `go/kpreview/safepath.go:60` | devolve o caminho resolvido, não o lexical | sim: o open usa o caminho resolvido | `TestResolvePathUnderRootOpenIgnoresSwappedSymlink` |
| `go/kp-striker/kp_striker.go:715` | a raiz é `KP_REPO_ROOT` absoluto; o cwd não é percorrido; raiz inválida ou `KP_ACP_BIN` relativo sai com 2 antes de qualquer exec; o `kp-redact` vem de `<KP_REPO_ROOT>/bin/kp-redact` ou do `PATH` só com resultado absoluto, nunca do `argv0` nem do cwd | sim: o `bin/` hostil fica fora do `PATH`, e nenhum `bin/kp-*`, `bin/kp-redact` nem `go/kp-acp/kp-acp` do cwd roda | `TestHostileCheckoutBinDoesNotEnterPATH`, `TestRunAllowlistedTool_D2_1_5_RejectsInvalidRoot`, `TestRun_D2_1_7_RelativeACPBinExits2`, `TestRun_D2_1_11_ByNameNeverUsesCwdRedact` |

`go/kp-stage4/main.go:125` resolve o binário do stage4, não um caminho do alvo, então não é linha.

## Residuais

Nenhuma linha continua aberta. Os três residuais de 2026-10-10 estão guardados: [#433](https://github.com/FabioLeitao/keen-platypus-share/issues/433), [#434](https://github.com/FabioLeitao/keen-platypus-share/issues/434), [#435](https://github.com/FabioLeitao/keen-platypus-share/issues/435).

Aspas curvas, o bundle adulterado e o texto de prompt do PR continuam falha esperada no corpus hostil. Não são confinamento de caminho nem de binário.
