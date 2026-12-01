# Issue taxonomy — types and labels

**Português (Brasil):** [ISSUE_TAXONOMY.pt_BR.md](ISSUE_TAXONOMY.pt_BR.md)

**Refs:** [keen-platypus#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254) (document and apply taxonomy), [#253](https://github.com/FabioLeitao/keen-platypus-share/issues/253) (bilingual pairs).

This page is the contract for **GitHub issue types** (organization-level: Task, Feature, Bug) and **repository labels** on `DataBoar/keen-platypus`. It does not replace plan text under `docs/plans/` or ADR bodies under `docs/adr/`.

## Scope

- **Types** answer “what kind of work is this?” (one type per issue, required on every new issue).
- **Labels** answer “where does it live?” (area), “what shape is the deliverable?” (form), or GitHub housekeeping (triage, community).
- Bulk relabelling of existing issues uses a **reviewed map** with dry-run before write ([#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254)); this document does not embed that map.

## GitHub issue types

The repository uses the organization’s three types. Pick **exactly one** per issue.

| Type        | Use when                                                                                                                                                                   | Examples                                                                                     |
| ----        | --------                                                                                                                                                                   | --------                                                                                     |
| **Task**    | Concrete, bounded work — implementation, docs, plans, spikes, CI, or operator runbook steps where the outcome is “done” rather than “new product surface”.                 | Doc slice, plan refresh, harness fix, spike with a written conclusion, applying a label map. |
| **Feature** | New or expanded **capability**, user-visible behaviour, or a roadmap idea that is not yet a single bounded task.                                                           | New `kp-*` command, Stage 5 design, epic umbrella before child tasks exist.                  |
| **Bug**     | Something is **wrong** versus agreed behaviour — regressions, incorrect output, broken gate, or a **security defect** (treat vulnerabilities as Bug, not a separate type). | Failing bats test on `main`, secret leak path, hook corrupting repo config.                  |

**Not types:** labels such as `epic`, `discussion`, or `question` classify shape or process; they do not replace Task / Feature / Bug.

## Repository labels

All labels below exist on the repository today. Names and descriptions are copied from GitHub (`gh label list`); do not rename in prose.

### GitHub default labels

| Label              | Description                                |
| -----              | -----------                                |
| `bug`              | Something isn't working                    |
| `documentation`    | Improvements or additions to documentation |
| `duplicate`        | This issue or pull request already exists  |
| `enhancement`      | New feature or request                     |
| `good first issue` | Good for newcomers                         |
| `help wanted`      | Extra attention is needed                  |
| `invalid`          | This doesn't seem right                    |
| `question`         | Further information is requested           |
| `wontfix`          | This will not be worked on                 |

### Keen Platypus area and form labels

| Label           | Description                                                              |
| -----           | -----------                                                              |
| `r&d`           | Research, radar or spike: the deliverable is knowledge, not product code |
| `plans`         | Deliverable is a plan or roadmap under docs/plans                        |
| `roadmap`       | Roadmap-level item                                                       |
| `code-security` | Epic #225: the code-security mission                                     |
| `security`      | Security finding, hardening or supply-chain work                         |
| `harness`       | Agent harness, ACP and the model-access boundary                         |
| `tui`           | Terminal UI                                                              |
| `ci-cd`         | CI, local gates, build and release tooling                               |
| `discussion`    | Async discussion thread (AIIDCOBPP chat)                                 |
| `epic`          | Epic or umbrella issue                                                   |
| `adr`           | Architecture decision record work                                        |
| `lynx`          | Latent Lynx retrieval integration and the Quati-Lynx-KP pipe             |

## How to choose type and labels

1. **Pick the type first** using the table in [GitHub issue types](#github-issue-types).
1. **Add at least one area or form label** from the Keen Platypus table (or `documentation` when the deliverable is docs). Triage-only labels (`duplicate`, `invalid`, `wontfix`) alone do **not** satisfy the area/form rule on new work.
1. **Layer GitHub defaults when they fit:** `bug` label often pairs with **Bug** type; `enhancement` may remain on older issues but prefer **Feature** type + a KP area label for new work; `good first issue` / `help wanted` / `question` are optional extras.
1. **Security:** use **Bug** type for defects; add `security` or `code-security` (and `ci-cd` when the fix is gate-only).
1. **Epics:** **Feature** or **Task** type depending on whether the epic tracks capability vs execution; always add `epic` and usually one mission label (`code-security`, `harness`, `lynx`, …).
1. **Do not guess on bulk backfill:** use the versioned map and dry-run ([#254](https://github.com/FabioLeitao/keen-platypus-share/issues/254)).

## Rules for new issues

- **Type is mandatory** (Task, Feature, or Bug) before the issue is considered triaged.
- **At least one area or form label** from the KP table above, or `documentation` when the work product is documentation.
- **Title and body** stay in English for cross-agent readability unless the operator explicitly asks for another language in that thread.
- **Closing keywords** in commits/PRs follow `AGENTS.md` (read the full issue thread before `Closes` / `Fixes`).

## Plan and ADR issues

Issues whose deliverable is under `docs/plans/` or `docs/adr/`:

- **Type:** usually **Task** (bounded doc/plan/ADR work); **Feature** only when tracking a not-yet-scoped capability in roadmap terms.
- **Labels (required pair):** `documentation` **plus** `plans` **or** `adr` (use `adr` for ADR-index work, `plans` for PLANS_TODO / hub / sprint docs).
- Do **not** expect a `PLAN_*.pt_BR.md` or translated ADR body — plans and ADRs stay English-only per [ADR-0011](adr/ADR-0011-documentation-policy-bilingual.md).

## Verified inventory

Counts below were derived with GitHub search on 2026-09-26 (`repo:DataBoar/keen-platypus type:<Task|Feature|Bug>`). [V]

| Metric                    | Count |
| ------                    | ----- |
| Issues (open + closed)    | 152   |
| Type **Task**             | 60    |
| Type **Feature**          | 70    |
| Type **Bug**              | 22    |
| Repository labels defined | 21    |

Re-run search before quoting these numbers in other docs; the map application in #254 can change label distribution without changing type totals.
