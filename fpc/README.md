# FPC local-only rewrites (ADR-0008)

Faithful ports of `bin/kp-harness-setup`, `bin/zero-review`, `bin/kp-health`,
Stage 4.5 **Layer A + orchestrator** (`kp-layer-a`, `kp-stage45`, issue #137),
**kp-passive-recon** (`tshark` Nível 2, issue #167 — never via zero), and Stage 5 wrappers
**`kp-deep-test`**, **`kp-sage-triage`**, **`kp-lynx-query`** (issue #169), and **`kp-review`**.
Layer C stays Go (`go/kp-layer-c/`, RE2). Layer A is local subprocess + JSON
(no regex-on-untrusted, no HTTPS) — FPC per measured fit (ADR-0008 item 2).

Issue **#138:** operator-facing `bin/` for these tools is a **Python** dispatcher
(`pywrap/`). This tree holds the native logic. Remaining bash-only `bin/` tools
are unchanged. `kpinstall.pas` prefers user-local installs (no sudo), then native
package managers; it downloads vendor scripts to a temp file (no `curl|sh` pipe).

## Layout

- `fpc/common/` — shared units (`kpcommon`, `kprecords`, `kpharness`, `kpzreview`, `kphealth`,

  `kpinstall`, `kpharnessinvoke`, `kplayera`, `kpstage45`, `kppassiverecon`, `kpdeeptest`,
  `kpsagetriage`, `kplynxquery`, `kpreview`, `kpvalidate`)

- `fpc/kp-harness-setup/kp_harness_setup.pas`
- `fpc/zero-review/zero_review.pas`
- `fpc/kp-health/kp_health.pas`
- `fpc/kp-layer-a/kp_layer_a.pas`
- `fpc/kp-stage45/kp_stage45.pas`
- `fpc/kp-passive-recon/kp_passive_recon.pas`
- `fpc/kp-deep-test/kp_deep_test.pas`
- `fpc/kp-sage-triage/kp_sage_triage.pas`
- `fpc/kp-lynx-query/kp_lynx_query.pas`
- `fpc/kp-review/kp_review.pas`
- `fpc/kp-recon-export/kp_recon_export.pas`
- `fpc/kp-recon-export-audience/kp_recon_export_audience.pas`
- `fpc/kp-code-review/kp_code_review.pas`
- `fpc/kp-code-review-pr-comment/kp_code_review_pr_comment.pas`
- `fpc/kp-validate/kp_validate.pas`
- `fpc/tests/` — `fpcunit` + `consoletestrunner` (ships with FPC; no extra package)

## Test

From repo root (also run by `./scripts/check-all.sh --fast`):

```bash
fpc -Mobjfpc -Scghi -O1 -Fufpc/common -FEfpc/tests fpc/tests/run_fpc_tests.pas
./fpc/tests/run_fpc_tests --all --format=plain
```

## Build

```bash
fpc -Mobjfpc -Scghi -O2 -Fufpc/common fpc/kp-health/kp_health.pas
```

Repo root is `KP_ROOT` if set, otherwise two directories up from the binary
(`fpc/<name>/` → repo) when `skills/` is present.

## Static linking (`-Xt`)

A no-dependency hello-world **does** link static with `-Xt` on FPC 3.2.2 here
(`ldd`: statically linked). These programs use `TProcess` (and `kp-health` uses
the sockets unit). On this Debian glibc + FPC 3.2.2 that combination fails at
link time with `undefined reference to '_DYNAMIC'` — the same *class* of
static-PIE/`dlopen` conflict documented for `opensslsockets`, but triggered by
process/socket RTL rather than OpenSSL. Default (dynamic) linking works; that
is what `check-all` compiles for `fpcunit`. Do **not** substitute
`-ccopt -static` (ADR-0008 / issue #125: `-Xt` is the FPC flag).
