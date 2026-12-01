# Confinement inventory

**Português (Brasil):** [CONFINEMENT.md](CONFINEMENT.pt_BR.md)

Measured on this commit with `git grep` over `go/`, production files only
(a `*_test.go` hit is not a row). The next commit changes the rows it fixes.

## How this was measured

```bash
git grep -n -E 'exec\.Command\("(git|gh)"' -- go ':!*_test.go'
git grep -n 'EvalSymlinks' -- go ':!*_test.go'
git grep -n 'no-ext-diff' -- go ':!*_test.go'
```

## Table

| file:line | what it does | guarded today | test |
| --- | --- | --- | --- |
| `go/kpgit/git.go:21` | runs bare `git` with `-C` on the target | yes: absolute path outside the target | `TestTrustedToolRejectsBinaryInsideRoot` |
| `go/kpgit/git.go:116` | `git diff --no-ext-diff --no-textconv` for one path | yes, for that diff | `go/kpgit` |
| `go/kpgit/read_at_ref.go:87` | bare `git cat-file` | yes: absolute path outside the target | blob read tests |
| `go/kpreview/diff_grounding.go:46` | bare `git diff --name-status` | yes: flags and absolute path | diff prep tests |
| `go/kpreview/diff_grounding.go:64` | bare `git diff -U0` with both flags | yes: flags and absolute path | added-line tests |
| `go/kpreview/diff_grounding.go:281` | bare `git rev-list` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/diff_grounding.go:297` | bare `git rev-parse` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/diff_grounding.go:390` | bare `git ls-files` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/review_grounding.go:197` | bare `git rev-parse --is-inside-work-tree` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/review_grounding.go:205` | bare `git remote` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/review_grounding.go:213` | bare `git rev-parse HEAD` | yes: absolute path outside the target | grounding tests |
| `go/kpreview/review_grounding.go:221` | bare `gh pr view` | yes: absolute path outside the target | none for a `gh` inside the target |
| `go/kp-code-security/snapshot.go:49` | bare `git rev-parse` | yes: absolute path outside the target | snapshot tests |
| `go/kp-code-security/snapshot.go:57` | bare `git remote` | yes: absolute path outside the target | snapshot tests |
| `go/kp-code-security/proposals.go:146` | bare `git cat-file` | yes: absolute path outside the target | proposal tests |
| `go/kp-inventory/scanscope.go:162` | bare `git` with `-C` | yes: absolute path outside the target | scope tests |
| `go/kp-publish/publish.go:229` | `gh` by absolute path outside the cwd; repo allowlist | yes: absolute path outside the cwd | `TestPublishGHRefusesBinaryInCwd` |
| `go/kpreview/safepath.go:60` | returns the resolved path, not the lexical one | yes: open uses the resolved path | `TestResolvePathUnderRootOpenIgnoresSwappedSymlink` |
| `go/kp-striker/kp_striker.go:715` | install root is absolute `KP_REPO_ROOT`; cwd is not walked; invalid root or relative `KP_ACP_BIN` exits 2 before any exec; `kp-redact` comes from `<KP_REPO_ROOT>/bin/kp-redact` or from `PATH` only as an absolute result, never from `argv0` or the cwd | yes: hostile `bin/` stays off `PATH`, and no `bin/kp-*`, `bin/kp-redact` or `go/kp-acp/kp-acp` runs from the cwd | `TestHostileCheckoutBinDoesNotEnterPATH`, `TestRunAllowlistedTool_D2_1_5_RejectsInvalidRoot`, `TestRun_D2_1_7_RelativeACPBinExits2`, `TestRun_D2_1_11_ByNameNeverUsesCwdRedact` |

`go/kp-stage4/main.go:125` resolves the stage4 binary, not a path from the target, so it is not a row.

## Residuals

No row stays open. The three residuals from 2026-10-10 are guarded: [#433](https://github.com/FabioLeitao/keen-platypus-share/issues/433), [#434](https://github.com/FabioLeitao/keen-platypus-share/issues/434), [#435](https://github.com/FabioLeitao/keen-platypus-share/issues/435).

Curly quotes, the tampered bundle, and PR prompt text stay gaps in the hostile corpus. They are not confinement of a path or a binary.
