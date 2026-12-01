# Operator Playbook — local model supervision

**Português (Brasil):** [OPERATOR_PLAYBOOK.pt_BR.md](OPERATOR_PLAYBOOK.pt_BR.md)

This playbook records supervision mechanisms proven in the R&D that preceded Keen Platypus. They
are human procedures and operating rules, not new tools. The global exact-verification policy is
in `AGENTS.md`; recon boundaries are in `skills/security-recon/SKILL.md`.

## The four mechanisms that worked

### 1. Tool discipline in `AGENTS.md`

When a task or stage prescribes an exact tool or command, the agent must run exactly that. Never
swap `gh` for `curl`, or `kp-cve-lookup` for an improvised lookup. On transient failure, retry up
to three attempts total. After the third failure, record the exact error and mark the conclusion as
unverified or partial; never turn missing verification into certainty.

This mechanism fixes process drift. It does not fix fundamental model incapability.

### 2. Outsource uncertain decisions to the human

If an LLM stage lacks enough evidence to conclude, it must ask. Present explicit candidates — for
example, three suspicious lines, one real hypothesis and two possible false positives — and request
manual confirmation. Do not let the model pick a hypothesis and declare certainty just to end the
turn.

Use this pattern for code review and for exploitability, mitigation, or severity correlation. The
human answer must be recorded alongside the evidence that prompted the question.

### 3. Stop tool calls and answer in text only

When an LLM stage enters a tool-call loop without progress, instruct explicitly: **stop using tools
and respond in text only**. The model should then produce a conclusion from what was already
observed, separating facts, hypotheses, and gaps.

This procedure recovered a correct conclusion in the real `latent-lynx#9` experiment after
discovery, verification, and a stalled edit attempt. It does not authorize inventing evidence: if
proof was not collected, the answer stays unverified.

### 4. Break a stuck loop with `Ctrl+C`

`Escape` cancels a queued message but does not necessarily stop the running turn. To stop a stuck
loop, use `Ctrl+C` and confirm the “Run cancelled” state. Then record where execution stopped and
do not treat an interrupted run as a completed run.

## Supervision procedure

1. Confirm the issue, target, and authorized scope before execution.
1. Check which tool or command the stage prescribes.
1. Observe whether the real tool was used and whether its output contains the cited evidence.
1. After failure, count attempts; on the third, stop trying variations and declare the gap.
1. If uncertain, ask the human to choose among explicit candidates.
1. If looping, try text-only mode; if still stuck, interrupt with `Ctrl+C`.
1. Publish only a conclusion that separates verified, partial, and unverified.

## Defense in depth: `PreToolUse` hook for dangerous Git

**Decision:** recommend installing the `PreToolUse` hook in the operator harness, preferably at
global scope to protect all sessions. Treat it as an additional mechanical speed bump, not Keen
Platypus code and not a substitute for human review, branch protection, or merge authorization.

Use `block-dangerous-git.sh` from the Git guardrails skill as the trusted source, install it at a
stable path in the harness environment, and make it executable. Then register it in harness
settings with a matcher for `Bash` calls, preserving existing hooks:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "/stable/path/scripts/block-dangerous-git.sh"
          }
        ]
      }
    ]
  }
}
```

The hook should return `exit 2` with an explanation when it recognizes patterns such as
`git push --force`, `reset --hard`, `clean -f`, `branch -D`, or `checkout/restore .`; otherwise
return `exit 0`. Before enabling it, validate merging with the real settings file and run a
controlled block and pass test.

**Mandatory limit:** this defense matches regex on the command string and is not bypass-proof.
Spacing variants, chaining such as `cd ... && git reset --hard`, or other shell forms may escape
the matcher. The hook reduces accidents and common mistakes but does not justify claiming
dangerous Git is impossible or replace other governance layers.

## Product requirement: native harness sandbox

The harness used by KP must offer native isolation for the process and its resources before any
product deployment. The pipeline processes output from untrusted targets and may run autonomously
without human approval at every step; prompt injection, model error, fatigue, and social
engineering must not make textual discipline the only barrier. That matters especially for a client
who triggers a “run all” mode without reviewing each step, but it also protects an experienced
operator on a bad day.

The sandbox must not block recon missions by default. Network must be a controlled decision:
approval gate or explicit allowlist for the authorized target, with host/port scope per mission;
never a blind block that makes authorized recon impossible. The control profile may be more
permissive for conscious internal use and more conservative or gated for client operation, but both
postures must preserve native isolation and target authorization.

Validated live against `zero` 0.8.0 (issue #61, 2026-09-10 — four real `zero exec` sessions
against a lab HTTP stub at `127.0.0.1:8899`, policy `mode=enforce network=deny`, backend
`linux-bwrap`): **blocks the mission** with enforcement on. (1) Without a grant, `exec_command`
with network hits the approval gate and the non-interactive session never runs `curl`. (2) With
persistent grant `exec_command (*) [allow]`, still blocked — grant is per tool; network is a
separate axis with no persistent concession. (3) With `--skip-permissions-unsafe`, the gate becomes
hard denial (“Sandbox block [network]”). (4) With the correct per-call mechanism
(`sandbox_permissions: with_additional_permissions` +
`additional_permissions: {"network": {"enabled": true}}`, 3 attempts), rejected: “approval
unavailable” — the adapter that would grant network does not exist in this build; only interactive
approval unlocks. Concepts `NetworkAllow`/`toolNetworkExempt` do not exist on the real config
surface (`sandbox: {}` empty = embedded defaults). Verdict: **documented blocker, not a
recommendation** — default-on enforcement makes autonomous recon pipeline infeasible on `zero`
0.8.0; failure is LOUD (no execution; the agent reported the block honestly in all 4 sessions,
no invented stdout). Test grant revoked (`grants list` empty), stub shut down. Re-evaluate when
the harness offers persistent network allowlist per authorized target; audience-aware posture
(internal permissive, client gated) remains raised by the operator, not decided.

## Ollama catalog hygiene: check live sessions before renaming or deleting a shared tag

Before renaming or deleting any shared Ollama tag — not only in KP, any bestial or session that
depends on the local catalog — check live sessions that may reference it. On 2026-09-08, tag
`qwen3-5-9b-latest-enfixed-agent-gpu75:latest` was deleted after hash confirmation that it was
the same blob as `qwen3.5:9b-gpu75`, without verifying that the `zero-review` session (tmux, active
all day) still had that exact tag configured as provider. The session ended up with blocked
diagnostics and a badge pointing at the deleted tag; `ollama ps` was empty at the time, but the
next inference in that session would have failed. The fix was recreating the old tag as a temporary
alias (`ollama cp`) until the session migrated to the new name.

Mandatory procedure, manual, no automation:

1. `tmux list-sessions` + `tmux capture-pane` on relevant sessions (`zero-review`, `codex-t14`, any

   active harness) — look for the tag name in the visible badge/config.

1. `ollama ps` shows only the model loaded now; it does not prove no session depends on the name

   later — an idle session may load again at any time.

1. Delete only after confirming no live session references the old name; or rename to the new name

   first while keeping the old alias until all sessions migrate, then remove the alias (`ollama rm`).

Applies to any local catalog name cleanup, not only the tag cited here as the real incident example
(issue #34).

## Real gap: write/edit on DSH was never removed

In the DSH `greptile-like` preset, removal of the generic write/edit tool was never actually
implemented. Reading the JavaScript showed `@deepseek-ai/dsh-tool-fs` registered `read`, `write`, and
`edit` together unconditionally; there was no toggle to remove `write`/`edit` alone. The model
repeated an out-of-scope edit attempt days later, and the test was aborted without a final
conclusion.

This is a **known risk, still without a decisive test**, not a success to claim. Keen Platypus
avoids the class today because its wrappers call specific tools and do not expose a generic
`write`/`edit` tool to the LLM over the target. If stage 4/5 gains an action tool in the future,
the mandatory test must inspect the real package/runtime composition and prove write capability
was removed — checking YAML or declared config alone is not enough.

## Lineage of `kp-code-review`

`~/.dsh/skills/code-review/SKILL.md` was the blueprint for the greptile-like mission: same
ruff, bandit, shellcheck, zizmor, and semgrep table, same “deterministic first, judgment second”
order, and the `FILE:LINE | summary | scenario` format. The DSH environment did not produce a
reliable review because an empty skill catalog confused the model; `kp-code-review` inherits the
skill design, not the environment that failed.

### Dogfooding habit — decision A.2 (#86)

**Evidence (A.1):** On merged PR #81 (`bin/kp-recon` and `bin/kp-vuln-scan`), `kp-code-review`
caught **0 of 3** real Bugbot findings (ShellCheck plus Semgrep `--config auto`; exit 0, no
actionable lines).

**Operator decision (2026-09-11, #86):** With that evidence — flow, redaction, and probe-order bugs
that ShellCheck and Semgrep `--config auto` do not model — **keep `kp-code-review` as the standard
mechanical pre-Bugbot baseline**, not a substitute. Run it before opening a PR (`check-all.sh`
already covers part of this) and **always complement with Bugbot** for logic, flow, and
trust-boundary security.

**Gap:** Issue #86 acceptance criterion 1 asked for dogfood runs on PRs #81, #83, and #84; only
**#81** was executed — **#83 and #84 were not run**.

**Historical correction (2026-09-14):** the real 2026-09-07 DSH retest (preset `greptile-like`,
model `qwen3:8.2B throttled`) was NOT a successful validation — it found the right bug again but
repeated 3× an out-of-scope `edit` attempt (architectural bug in `dsh-tool-fs`, which registers
read+write+edit together with no toggle) and the operator aborted the test after ~6h wall clock
without a closed conclusion (full detail: CHIRP_SESSION_HANDOFF §132, vault `lab-op/infra`). A
comment in `bin/kp-code-review` called this a “winning combo” — wrong; corrected the same date.
## The LLM judgment layer of the greptile-like mission was never validated end to end.

### Actual state and how to test (2026-09-14)

`bin/kp-code-review` and `bin/kp-code-review-pr-comment` are 100% deterministic (no LLM). The
`code-review` skill (`skills/code-review/SKILL.md`) must be installed with
`zero skills add ./skills/code-review` before any `zero` session can see it (same doctrine as
#102). Correct invocation inside a `zero` session:

```
/code-review <path>
```

Do not write your own instruction on top — `/<skill-name> [args]` injects the full skill content
(Hard rules, etc.) verbatim; repo `AGENTS.md` is loaded automatically by `zero` every session
(`projectContextFiles` in `internal/agent/system_prompt.go`), no manual reference needed.
(`/<skill-name>` was already documented and tested on DSH two weeks before this date —
CHIRP_SESSION_HANDOFF_2026-08-31 — “exact equivalent of Claude Code slash-invocation”; what is new
here is only confirming `zero` follows the same convention.)

## Real tests 2026-09-14 (full harness, `zero`), triangulated variable by variable:

| Variable tested                                                 | Correct configuration used                                               | Result                                                                                                                                                                                                                                                                                                                                               |
| ---                                                             | ---                                                                      | ---                                                                                                                                                                                                                                                                                                                                                  |
| Provider `zero`                                                 | `zero-review-qwen3-8b-ctx16k-latest` (provider name, not raw Ollama tag) | timeout anyway                                                                                                                                                                                                                                                                                                                                       |
| Model                                                           | `qwen3-8b-ctx16k:latest` (real tool-caller confirmed in preflight)       | timeout anyway                                                                                                                                                                                                                                                                                                                                       |
| Loaded context                                                  | 16384 (`ollama ps` confirmed, specific tag)                              | timeout anyway                                                                                                                                                                                                                                                                                                                                       |
| Binary/timeout                                                  | `zero-patched` + `ZERO_RESPONSE_HEADER_TIMEOUT=300s`                     | lasted full 300s, no response                                                                                                                                                                                                                                                                                                                        |
| Machine                                                         | confirmed clean (no `cargo`/`rustc`, load ~2–3)                          | timeout anyway                                                                                                                                                                                                                                                                                                                                       |
| `think:false` on OpenAI-compat payload (`/v1/chat/completions`) | tested direct via curl, same trivial prompt                              | **timeout anyway (30s, no response)** — `think:false` is documented as working on Ollama native `/api/chat` (not tested here), not confirmed on the OpenAI-compat endpoint `zero` uses. Do not assume it fixes this because it worked elsewhere — see `reference_ollama_local_llm_optimization_tricks_2026-09-02` (memory) for the original finding. |

Real sandbox finding: `gh pr diff`/`gh pr view` called from inside `zero` fail with “permission
denied” reading `~/.config/gh/hosts.yml` — same file readable outside `zero` by the same user.
Same family as the documented blocker (issue #61, `linux-bwrap`, default `network=deny`) — here
it is `gh` config access, not raw network. The model recovered without hallucinating: read files
directly from the local checkout instead of inventing the diff.

Real OpenRouter free-tier rate limits: `nemotron-3-ultra-550b`, `nemotron-3-super-120b`, and
`gemma-4-31b-it` hit overload/rate-limit errors in 3/3 attempts within ~30min — not our bug,
real provider congestion at that time.

**Framing correction:** “not viable” above is about interactive use with a deadline. If the result
is not urgent and is free (client idle hardware, no API cost), waiting hours for a correct answer
may be the right trade-off — aligns with the product’s local-first doctrine. Not tested whether
the call eventually completes given enough unsupervised time.

`bin/kp-review` (real, full harness, same pattern as `kp-validate`) and `bin/kp-review-phased`
(spike, bypass) are both in the repo (`keen-platypus#108`, draft). The bypass proved it does not
work for this mission — the model tries to emit a tool call even with none declared; this mission
needs the real harness, no exception. Full replicable finding: `keen-platypus#8`, comment
2026-09-14 (<https://github.com/FabioLeitao/keen-platypus-share/issues/8#issuecomment-5672032285>).

`kp-code-review-pr-comment` should work even against an already merged PR (GitHub review comment API
accepts that while commit/diff resolve) — not live-tested yet because posting is a visible action
that needs explicit confirmation first. `bin/kp-notify-signal`/`bin/kp-notify-webhook` (issues
#55/#56) are an alternate/complementary notification path, already real and opt-in.

## Why every task starts as an issue

On 2026-09-07, a real PR was opened without authorization by interpreting “gh is authenticated” as
a green light. The PR was closed, but GitHub kept the number and record in the fork history. That
incident originated the **always an issue** doctrine: every task dispatched to an agent must start
as a trackable issue before work; available authentication never equals authorization to open a PR,
comment, publish, or change external state.

This rule is process and governance. It does not create an exception for “small” tasks and does not
replace explicit approval to merge.
