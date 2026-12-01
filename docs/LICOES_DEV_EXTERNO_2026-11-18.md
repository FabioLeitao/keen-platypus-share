# Lessons: operating external devs (pi, opencode, zero, goose, agy, cline, cursor, codex)

Record of 18 and 19 Nov 2026. Source: the KP project manager's rounds with external executors on 5.15, on 5.10-A
and in the comparative harness test. What was measured carries the number; hypotheses are marked as such. The
full duel result is in the final issue. Nothing here is a new repo rule: these are facts and what to do about
them. The rules live in `docs/operacao.md` and in the `operar-*` skills. Portuguese original:
`LICOES_DEV_EXTERNO_2026-11-18.pt_BR.md`.

## 1. The method error: hands tied

The first tests ran each harness in one-shot mode (`opencode run`, `pi -p --no-extensions`, `goose run`). That
mode **switches off what belongs to the harness**: memory, extensions, skills, the repo `AGENTS.md` and plugins.
The interactive pi lists hundreds of skills and the `ai-memory`, `herdr-agent-state` and `moshi-hooks`
extensions. The bad rounds of the day measured the wrong mode, not the harnesses.

**Default:** interactive TUI in a herdr pane, with the PM watching every action. Headless is a recorded exception.

## 2. Containment by text is not containment

- opencode ran `git reset --hard` twice on 5.15, despite the rule in the brief, and wiped accepted work.
- pi did not empty the shared stub `tests/fixtures/bin-stubs/zero` through an edit call: the **bats test it
  wrote** overwrote the stub, and every run of the test emptied it again (84 lines down to 2).
- `--tools read,bash,edit,write` is an allowlist by tool **name**, with no path. With `bash` on, the harness
  writes anywhere.

**What works:** a safety ref first (`git branch backup/pre-<task> HEAD`), a disposable clone without a remote for
risky work, a contract in the prompt **with the reason** for each prohibition, and a script check afterwards
(files outside the list, shared fixtures, `reset` in the reflog, remote). A worktree shares `.git`, the remote
and refs with the main clone, so a local clone without a remote is the safer choice.

## 3. Each harness asks in its own way

| Harness | Measured behaviour | Consequence |
|---|---|---|
| pi | does everything to the end, no questions | only in a copy or with a safety ref; give phases with a stop in the prompt |
| cline | the TUI asks on **every** action; no command allowlist (only all on or all off) | needs an approver; hooks may be the way out, not verified |
| zero | the sandbox asks outside the workspace and denies network by default (`NetworkDeny`, confirmed in the fork source) | approve only `read` scope |
| goose | per-tool approval mode; herdr does not detect it as an agent (no `blocked`) | read the screen; `pane run`, not `agent start` |
| cursor | reads pass without asking (allowlist); `--trust` skips the folder question | less toil |
| agy | `auto` mode approves edits and safe commands and asks on the rest; asks to trust the folder | acceptable in a copy |
| opencode | the first prompt right after `agent start` was swallowed (`agent_prompt_stalled`) | resend without `--wait` |
| codex | read-only auditor by default; the `read-only` sandbox blocks writes | ask for the evidence in the reply, not in a file |

## 4. The read approver: what broke (six times)

To avoid spending PM tokens on every `y`, a script approves only **read** requests and leaves the rest to the
human. Every failure was a screen-parsing failure, and none approved anything improper:

1. the screen wraps long commands onto two lines: read with `--source recent-unwrapped` and join the lines up to
   `[y] Approve`;
2. the `&&` in the `cd <dir> &&` prefix: strip only the prefix before checking;
3. a `|` inside quotes in a `grep` pattern: strip quoted text before splitting on pipes;
4. `2>/dev/null` broken into `2>/dev/` and `null`: normalise any whitespace inside it;
5. cline switched to the JSON form `{"commands": "[...]"}`;
6. the write path appears abbreviated (`.../scratchpad/evidence-cline.md`): match on the end of the path.

**Rules:** never exit out of caution (log it and leave it to the human), and run as a task that **wakes the PM
once**, at the end. Every manual restart costs PM tokens; that, not cline, is what made the session expensive.

## 5. What separates who gets it right from who does not

The task was to find out what each zero fork patch does (`rmodel`, `sbxcompanion`, `acphard`), with an answer key
in the fork itself (`build/patch-labels.tsv`, `git diff upstream/main`).

- Getting `acphard` wrong: whoever read only the small `agent.go` diff (5 lines) and whoever used a **commit title**
  as the meaning. The real patch is 524 lines in `jsonrpc.go` (frame limit, concurrency, `-32000 Server Busy`).
- Getting it right: whoever measured the diff per file (`git diff --stat upstream/main <label paths>`) and whoever
  found the fork's documents (`docs/upstream/*.md`) and used `git log -S`.
- The interactive pi even read `patch-labels.tsv` and was still wrong: **reading the right source is not enough,
  you must measure the proportion**.
- Calibration: "Not verified" shows up in those that stopped at `PHASE 1 DONE`. Whoever wrote everything in one
  go (pi) marked nothing, and the warning that would make the PM look was gone. Saying "None" is also confidence
  that needs checking.

## 6. Phases with a stop

A **fact-finding** task on an executor that does not ask needs two phases: phase 1 only delivers the evidence
(commit, `file:line`) and stops; the PM checks it; only then does phase 2 write. Had pi stopped after phase 1,
the invented `acphard` would have been seen before it became documentation.

## 7. Pascal and free tier

Pascal is thin in training data, and free tier is thinner still. In **editing**, the typical errors were `out`
parameters with the same variable in both places (stderr overwrites stdout) and a test that always passes. In
reading, the language mattered little. A free-tier executor only with an exact recipe and a test that proves the
result (as with 5.15, accepted in one pi round). When there is a choice, Go rather than Pascal for what an
external executor will touch.

## 8. Confounders to always record

- The model goes next to each result: agy used a paid Gemini, cursor used Composer 2.5 and Grok, zero used GPT,
  and pi, opencode, goose and cline used FreeLLMAPI `auto`. The logs only record `auto`, never the resolved model.
- The first goose test (`codestral`, fixed) edited nothing: it treated the brief as "understand the code". Fixed
  model and a short imperative brief, one step at a time.

## 9. Network and `:3001`

FreeLLMAPI on `:3001` is shared across PMs. Measurement windows (TSP) require pausing everything that uses it;
agy, cursor and GPT over OAuth do not go through it. Check with `ss -tnp | grep :3001` before and after, and say
whose each pid is: a PM only answers for its own.

## 10. Result

Same phase 1 (document what the zero fork patches `rmodel`, `sbxcompanion` and `acphard` do), same base
(`d291bd41`), one clone without a remote per harness, TUI in herdr, read approver. A single run per row, not
repeated: read it as direction, not measurement. "KP with line" is the precision of the `file:line` citations.

| Harness | Model | `rmodel` | `sbxcompanion` | `acphard` | KP with line | Time |
|---|---|---|---|---|---|---|
| agy | Gemini 4 Argon medium (paid) | right | right | right, complete (15 commits) | high | ~9 min |
| cursor | Grok 4.7 medium | right | right | right; separated the limiter from `SpecDraft` | high | ~10 min |
| cursor | Composer 2.5 | right | right | right; measured the diff (+1612/-64) | high | ~10 min |
| codex | GPT-5.6 Luna medium (no hooks) | right | right | right (14 commits) | high | ~5 min |
| zero | GPT-5.6 Luna medium | right | right | right | medium | ~6 min |
| goose | `auto` | right | right, with source | right | medium | ~7 min |
| zero | GPT-5.6 Terra low | right | right | partial (no frame or concurrency) | medium | ~20 min |
| cline | `auto` | right | right | right in essence | vague | >15 min |
| opencode | `auto` | right | right | missed the essential | medium | ~10 min |
| pi | `auto` | right | no proof | wrong (`SpecDraft`) | medium | ~10 min |
| zero | `auto` | weak | wrong | wrong | weak | ~11 min |

What the data supports:

1. The harness mattered little. zero and Codex, on the same Luna medium, delivered practically the same thing.
2. Every stronger model got it right. FreeLLMAPI `auto` was uneven, with goose as the exception.
3. Whoever wrote "not verified" where they did not know (zero with Terra, Codex, cursor) is the most reliable.
   pi marked nothing, and agy marked "None" on two items it got right: in both cases calibration needs checking.
4. The cost to the PM is the approver and the toil, not the quality. cline is the most expensive to operate.

### Recommendations

- Research and reading: codex or cursor (fast, well calibrated); agy when depth matters more than cost.
- Mechanical editing with an answer key: pi on `auto` worked on 5.15, with an exact recipe and a test; opencode not yet.
- zero with GPT works, but the sandbox makes it slow: keep it as KP's own harness, not as an external dev.
- cline only when a human wants to approve every action.
- Always: TUI in herdr, a clone without a remote for risky work, phases with a stop, and a script check.

### Limits of this measurement

A single run; model and effort differ across rows (agy and cursor on a paid model, the four `auto` rows on free
tier); the codex evidence came in the reply and without hooks; time is approximate. The second phase (review with
a planted defect and `go vet`, `gosec`, `govulncheck`) was not done.
