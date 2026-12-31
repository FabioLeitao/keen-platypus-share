# Hermetic test suite — `bin/kp-*` wrappers (issue #80)

Automated **behavior** tests for Keen Platypus shell wrappers. No real network,
no real `nmap`/`nikto`/`whatweb`/`curl` from the OS — stubs under
`tests/fixtures/bin-stubs/` prepended to `PATH`.

## Run locally

```bash
sudo apt install bats parallel pandoc   # pandoc only for kp-publish tests; parallel runs the bats files at once (KP_BATS_JOBS=1 to opt out)
chmod +x scripts/run-kp-tests.sh
./scripts/run-kp-tests.sh
```

Wall-clock gate: **< 30s** (configurable via `KP_TEST_MAX_WALL_SEC`).

## Rituals (local gates)

Shared library: `scripts/lib/kp-gates.sh`. Install hooks once: `./scripts/install-hooks.sh`.

| Ritual | When | Scope | Typical time (2026-09-26, this machine) |
| ------ | ---- | ----- | --------------------------------------- |
| `./scripts/lint-only.sh` | Any time; docs/style | Whole repo lint/docs gates | ~3 s |
| **pre-commit** hook | `git commit` | Staged shellcheck, ruff/bandit, markdown + docs guards, plans/ADR, man when relevant | ~2–15 s |
| `./scripts/quick-test.sh <file>` | One test file | `.bats` → bats; `tests/test_*.py` → unittest; `pywrap/tests/test_*.py` → discover | Seconds |
| `./scripts/check-all.sh --fast` | Iteration / pre-push fallback | Includes this bats suite + gitleaks + rewrites | **~194 s** wall |
| `./scripts/check-all.sh` | **Before any PR** (full `security.yml` mirror) | Semgrep, actionlint, OSV, etc. | ~6+ min |

Example focused runs:

```bash
./scripts/quick-test.sh tests/bats/kp_pre_commit_hook.bats --filter 'ruff violation'
./scripts/quick-test.sh tests/test_markdown_lint.py
```

Hooks unset `GIT_*` before running checks (see `tests/bats/kp_git_env_isolation.bats` and
`tests/bats/kp_pre_commit_hook.bats`). Details: `SETUP.md` §3.

## Pre-push / pre-PR (full CI mirror)

```bash
chmod +x scripts/check-all.sh
./scripts/check-all.sh --fast    # pre-push hook + manual ritual (~194 s measured here)
./scripts/check-all.sh           # espelha security.yml inteiro (~6+ min; Semgrep varia)
```

Deps extras no run completo: `pipx install zizmor==1.30.0`, semgrep no PATH (ex. `~/bin`).
Binários pinados (gitleaks, actionlint, osv-scanner) bootstrap em `scripts/.cache/` na primeira execução.

Ver issue #84.

## Layout

| Path                          | Role                                                      |
| ---                           | ---                                                       |
| `tests/bats/*.bats`           | Test cases (bats-core)                                    |
| `tests/bats/test_helper.bash` | `KP_ROOT`, fixture paths, PATH stubs                      |
| `tests/fixtures/`             | Canned tool output, envelopes, redact inputs              |
| `tests/fixtures/bin-stubs/`   | Fake `nmap`, `curl`, `whatweb`, `nikto`, `zero`, `ollama` |

## Named regressions (issue #80)

1. **Env var mismatch** — `kp_env_deprecation.bats`
1. **Shell function shadowing** — `kp_wrapper_invocation.bats`
1. **`kp-redact` stdin / false-clean** — `kp_redact.bats`
1. **Stage 4.5 Layer C flags + Layer A harness routing** — `kp_stage45.bats` (issue #115)

CI job: `.github/workflows/security.yml` → `kp-bins-hermetic`.
