# Agent rules for this repository

## Complete GitHub threads (before you act)

Before implementing, committing, closing, or declaring a slice complete: read
the **entire** issue body and **every paginated comment** through the last page.
PR-driven work also requires the full PR conversation, reviews, and inline
findings. Do not treat the title, a summary, or the first comment page as
enough.

Do not close an issue or PR with `Closes` / `Fixes` (or the GitHub close
button) unless that full read is done. A later commit that “aligns the close
list” can still contradict the same-day thread — finish the comments first.
This file is the runtime rule (DataBoar/data-boar#1953); playbooks are not a
substitute.

## Verification commands

- When a task or stage prescribes an exact command or tool, run that exact command. Never
  substitute a different tool or approach.
- If the prescribed verification fails, retry it up to 3 total attempts.
- After the third failure, report the exact error and mark the conclusion unverified or partial.
  Never fabricate a verified result.

This rule is global agent/harness policy, motivated by the `latent-lynx#9` experiment where exact
`gh` verification recovered a finding that an improvised unauthenticated `curl` path missed.

## Harness-agnostic, always (repeated 8x by the operator on 2026-09-14 before this was written down as a rule)

KP defines mission, evidence, and doctrine; **the harness** supplies session, model, and
capabilities (keen-platypus#50). This means: never hardcode a specific harness invocation (e.g.
`zero exec ...`) as a fixed string inside a script or prompt, as if it were the only harness KP
will ever use. Route it through a single configurable point instead — an env var with a sane
default (e.g. `KP_HARNESS_CMD="${KP_HARNESS_CMD:-zero}"`) is enough; no elaborate abstraction
needed (YAGNI still applies). The test: could a future contributor swap the harness without
touching every script that calls one? If not, it's not agnostic yet.

This was already written as knowledge in `docs/OPERATOR_PLAYBOOK.md`, `docs/LESSONS_LEARNED.md`,
and `docs/plans/PLAN_KEEN_PLATYPUS_ROADMAP.md` before today — never as an enforced rule in this
file, which is why it kept needing to be restated. Documented intent in a plan doc is not the
same as an applied rule; this file is the one an agent actually consults before acting.

Two corollaries, same principle, also restated by the operator today:

- **LLM calls load the real skill, never a hand-assembled substitute.** Every LLM invocation in
  KP must load the actual skill file plus this file through the harness's own mechanism (e.g.
  the harness's native skill-loading, not grepping "Hard rules" out of a `SKILL.md` and pasting
  it into a raw prompt). Confirmed today (keen-platypus#102): the harness resolves skills through
  its own `skillsDir()` — if a headless/scripted invocation doesn't point at that correctly, it
  silently runs with no skill loaded and nothing complains. Verify the skill is actually loaded
  (e.g. grep for skill-specific text in the transcript/output), never assume it from the command
  line alone.
- **Deterministic logic is script/bytecode/binary, never duplicated ad hoc** — including under
  the TUI, which should call the same deterministic tool the CLI does, not reimplement its logic
  a second time. See keen-platypus#76 for the in-progress language evaluation for new
  deterministic components; existing `bin/kp-*` scripts stay as they are until that resolves.

## Local-model timing (before concluding anything is slow/broken)

- Run `uptime` and `free -h` before trusting any timing measurement against a local Ollama model.
  A prior test's dangling process (an orphaned `zero`/`zero-review` tmux session, a concurrent
  `cargo`/build job, another agent's model still loaded) is a more likely explanation for a sudden
  slowdown than the model or the harness. Close dangling `zero-review` sessions right after each
  test instead of leaving them idle — this alone dropped `load average` from 9.96 to 1.54 on a
  4-core machine (2026-09-14).
- Don't conclude a local model is "too slow"/"broken" from one test — check the exact variables
  that changed (provider, model tag, loaded context via `ollama ps`, machine load) before drawing
  a conclusion, and check whether a validated optimization (e.g. `think:false` for
  qwen3/deepseek/granite/nemotron_h architectures) has already been tried.

Motivated by 2026-09-14's `kp-review` investigation — a real negative result held up under
triangulation, but two separate near-misses (a false "still running" read caused by a `pgrep`
pattern matching its own watcher script, and machine load from dangling sessions/concurrent
builds) could each have produced a wrong conclusion if not checked directly. Full methodology:
`keen-platypus#8` comment, 2026-09-14.

## PR batching — never one PR per issue in a themed queue

**Canonical decision:** [data-boar ADR 0092 (proposed, tracked in data-boar#1927)](https://github.com/DataBoar/data-boar/issues/1927)
— this repo's `docs/adr/ADR-0003-umadr-canonical-reference-stub.md` references it. Do not paste
the full ADR here; link and comply.

Real, measured incident (2026-09-16): a themed queue (retiring bash from `kp`) was dispatched as
4 separate issues, each closed with "open a PR" — issues #165/#173/#177/#180 became PRs
#172/#175/#179/#181. Each PR re-ran the full FPC+Go+Rust cross-compile matrix from scratch (fixed
per-PR cost, independent of diff size). Result: `keen-platypus` alone consumed 74.5% of the org's
entire monthly Actions-minutes budget in 8 days, and was the direct cause of an org-wide CI block
that night.

**Rule for any agent dispatching a themed queue in this repo (Cursor, Claude Code, or other):**
before opening the first issue of a batch, decide how many PRs the *whole batch* should produce —
normally **one**, or a small number only for genuinely independent tracks. Do not instruct
"open a PR" at the close of each individual issue; batch related issues into one dispatch that
ends in one PR covering the batch.

## Source file size: new code goes in a new unit (ADR-0023)

No source file grows past **1,200 lines** (`wc -l`). `scripts/check-unit-size.sh` enforces it in
`./scripts/check-all.sh` and `--fast`. When a task adds behaviour, put it in a new unit (FPC), file
(Go, Rust, shell) or module that owns that responsibility, and test it there; never fatten a file that
is near or above the limit, and never add routines to a frozen interface such as `kpreviewphased`.
Do not split a file only to get under the number either: a split follows a responsibility, and every
new unit must pay for itself (small interface, more than one caller, or its own ADR).
A file above the limit is allowed only through a line in `scripts/unit-size-exceptions.tsv`
(path, ceiling, `#issue`, reason). The ceiling only goes down; a new entry or a higher ceiling needs
its own issue opened by the project manager, cited in the line.

## Before opening a PR

Any agent (Cursor, Claude Code, or other) working in this repository must:

1. Run **`./scripts/check-all.sh --fast`** before opening or updating a PR (shellcheck + the
   hermetic bats suite + gitleaks + Semgrep — the same `semgrep scan` as the CI job — and
   `scripts/ci-parity.sh`). That parity gate rebuilds each job's PATH from
   `.github/workflows/security.yml` plus the Ubuntu 24.04 runner image (`shellcheck` and `gh`
   are on the image; `gitleaks` is not) and runs the suite in a tree whose parent has no
   sibling checkout. Do not push while it is red.
2. If the diff touches **`.github/workflows/`**, prefer the full **`./scripts/check-all.sh`**
   (also actionlint and zizmor).
3. If the diff touches any **`skills/*/SKILL.md`**, run **`bin/kp-harness-setup`** first. A
   `SKILL.md` edit makes every locally-installed copy of that skill stale
   (`~/.local/share/zero/skills/skills.lock` hash mismatch), which fails `kp-health`'s skill
   check and, with it, unrelated `kp-health` bats tests (keen-platypus#101/#102) — not a bug in
   your change, just a local-install step the edit itself doesn't trigger automatically yet.

**Git hooks (automatic safety net):** after cloning, run **`./scripts/install-hooks.sh`**
(see `SETUP.md` §3). This sets `core.hooksPath=.githooks`:

- **pre-commit** — fast shellcheck on staged `bin/kp-*` and `scripts/*.sh` only.
- **pre-push** — `./scripts/check-all.sh --fast`; blocks the push on failure.

The hooks **do not replace** running `check-all` manually when the operator or an agent wants
explicit confirmation before a commit/PR; they guard against the "forgot to run it locally"
pattern that has already broken CI in the data-boar ecosystem.
