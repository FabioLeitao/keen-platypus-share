# Documentation index

**Português (Brasil):** [README.pt_BR.md](README.pt_BR.md)

Keen Platypus keeps human documentation under **`docs/`** and a few repository-root
guides. Runtime-loaded agent files (`AGENTS.md`, `skills/*/SKILL.md`) stay
English-only per [ADR-0007](adr/ADR-0007-runtime-docs-english-only.md).

Use this page to find guides by topic and to switch language when a **pt-BR**
mirror exists.

## Documentation policy (summary)

Full contract: **[ADR-0011 — Bilingual documentation policy](adr/ADR-0011-documentation-policy-bilingual.md)** (Accepted; Decision 8 — external-tier docs do not markdown-link into `docs/plans/`; see ADR-0011 and `tests/test_docs_external_no_plan_links.py`).

| Rule                   | Detail                                                                                                                                                                                                                        |
| ----                   | ------                                                                                                                                                                                                                        |
| Canonical language     | **English** (`<name>.md`) is written first when behaviour changes.                                                                                                                                                            |
| Brazilian Portuguese   | Mirror as `<name>.pt_BR.md` in the same directory, kept in sync with EN.                                                                                                                                                      |
| Language switchers     | Top of **both** files when a pair exists (see ADR-0011).                                                                                                                                                                      |
| English-only (no pair) | `docs/plans/PLAN_*.md`, `PLANS_TODO.md`, `PLANS_HUB.md`, `DECISION_*.md`, all `docs/adr/ADR-*.md` bodies, `AGENTS.md`, every `SKILL.md`, generated plan blocks, troff `docs/man/*.{1,5,7}` (see paired `docs/man/README.md`). |
| Locale                 | pt-BR uses **Brazilian** vocabulary (enforced by `tests/test_docs_bilingual_policy.py` and `tests/test_docs_pt_br_locale.py`).                                                                                                |

Migration slices **Qb3–Qb7** (issue #253 (dev repo issues #253))
delivered EN/pt-BR pairs for all in-scope human Markdown guides; `BACKLOG_DOCS` in
`tests/test_docs_bilingual_policy.py` is **empty** as of Qb7 close-out. Generated troff under
`docs/man/*.1` / `*.5` / `*.7` stay English-only (see ADR-0011); only `docs/man/README.md` has
a pt-BR pair.

## Repository root

| Topic                  | English                           | Português (pt-BR)                             |
| -----                  | -------                           | -----------------                             |
| Project overview       | [README.md](../README.md)         | [README.pt_BR.md](../README.pt_BR.md)         |
| Changelog              | [CHANGELOG.md](../CHANGELOG.md)   | [CHANGELOG.pt_BR.md](../CHANGELOG.pt_BR.md)   |
| Install and toolchain  | [SETUP.md](../SETUP.md)           | [SETUP.pt_BR.md](../SETUP.pt_BR.md)           |
| One end-to-end mission | [QUICKSTART.md](../QUICKSTART.md) | [QUICKSTART.pt_BR.md](../QUICKSTART.pt_BR.md) |
| Agent runtime rules    | [AGENTS.md](../AGENTS.md)         | — (English-only)                              |

## Usage and configuration

| Topic                         | English                                  | Português (pt-BR)                                    |
| -----                         | -------                                  | -----------------                                    |
| CLI, pipeline, harness        | [USAGE.md](USAGE.md)                     | [USAGE.pt_BR.md](USAGE.pt_BR.md)                     |
| Scanner config loaded         | [SCANNER_CONFIG_LOAD.md](SCANNER_CONFIG_LOAD.md) | [SCANNER_CONFIG_LOAD.pt_BR.md](SCANNER_CONFIG_LOAD.pt_BR.md) |
| Hostile corpus                | [HOSTILE_CORPUS.md](HOSTILE_CORPUS.md) | [HOSTILE_CORPUS.pt_BR.md](HOSTILE_CORPUS.pt_BR.md) |
| Confinement inventory         | [CONFINEMENT.md](CONFINEMENT.md) | [CONFINEMENT.pt_BR.md](CONFINEMENT.pt_BR.md) |
| Lowered-bar detector          | [LOWERED_BAR.md](LOWERED_BAR.md) | [LOWERED_BAR.pt_BR.md](LOWERED_BAR.pt_BR.md) |
| Technical guide               | [TECH_GUIDE.md](TECH_GUIDE.md)           | [TECH_GUIDE.pt_BR.md](TECH_GUIDE.pt_BR.md)           |
| Troubleshooting               | [TROUBLESHOOTING.md](TROUBLESHOOTING.md) | [TROUBLESHOOTING.pt_BR.md](TROUBLESHOOTING.pt_BR.md) |
| Man pages (generated catalog) | [man/README.md](man/README.md)           | [man/README.pt_BR.md](man/README.pt_BR.md)           |

## Deploy

| Topic        | English                              | Português (pt-BR)                                |
| -----        | -------                              | -----------------                                |
| Deploy notes | [deploy/DEPLOY.md](deploy/DEPLOY.md) | [deploy/DEPLOY.pt_BR.md](deploy/DEPLOY.pt_BR.md) |

## Internal and operator guides

| Topic                          | English                                        | Português (pt-BR)                                          |
| -----                          | -------                                        | -----------------                                          |
| Mission and pipeline (“soul”)  | [SOUL.md](SOUL.md)                             | [SOUL.pt_BR.md](SOUL.pt_BR.md)                             |
| Operator playbook              | [OPERATOR_PLAYBOOK.md](OPERATOR_PLAYBOOK.md)   | [OPERATOR_PLAYBOOK.pt_BR.md](OPERATOR_PLAYBOOK.pt_BR.md)   |
| Lessons learned                | [LESSONS_LEARNED.md](LESSONS_LEARNED.md)       | [LESSONS_LEARNED.pt_BR.md](LESSONS_LEARNED.pt_BR.md)       |
| Assurance case (OWASP mapping) | [ASSURANCE_CASE.md](ASSURANCE_CASE.md)         | [ASSURANCE_CASE.pt_BR.md](ASSURANCE_CASE.pt_BR.md)         |
| Release provenance             | [RELEASE_PROVENANCE.md](RELEASE_PROVENANCE.md) | [RELEASE_PROVENANCE.pt_BR.md](RELEASE_PROVENANCE.pt_BR.md) |
| Code-security run receipt v1   | [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)         | [RECEIPT_SCHEMA.pt_BR.md](RECEIPT_SCHEMA.pt_BR.md)         |
| Code-security repo inventory v1 | [INVENTORY_SCHEMA.md](INVENTORY_SCHEMA.md)   | [INVENTORY_SCHEMA.pt_BR.md](INVENTORY_SCHEMA.pt_BR.md)     |
| PIPE (HITL; not shipped)       | [PIPE.md](PIPE.md)                             | [PIPE.pt_BR.md](PIPE.pt_BR.md)                             |
| Issue types and labels         | [ISSUE_TAXONOMY.md](ISSUE_TAXONOMY.md)         | [ISSUE_TAXONOMY.pt_BR.md](ISSUE_TAXONOMY.pt_BR.md)         |
| **This index**                 | [README.md](README.md)                         | [README.pt_BR.md](README.pt_BR.md)                         |

## Plans and PMO (English only)

Plans are execution specs and stay **English-only** (no `PLAN_*.pt_BR.md`). Start at the hub:

| Resource               | Link                                                               |
| --------               | ----                                                               |
| Plans hub (auto table) | [plans/PLANS_HUB.md](plans/PLANS_HUB.md)                           |
| Sequential to-dos      | [plans/PLANS_TODO.md](plans/PLANS_TODO.md)                         |
| Sprints and milestones | [plans/SPRINTS_AND_MILESTONES.md](plans/SPRINTS_AND_MILESTONES.md) |

## Markdown lint

KP enforces SonarQube-aligned Markdown rules in **`tests/test_markdown_lint.py`** (MD009, MD012,
MD024, MD031, MD034, MD036, MD051, MD060; no MD013 line-length). Auto-fix most spacing and fence
issues with:

```bash
python3 scripts/fix_markdown_sonar.py
```

Use **`--skip-md036`** when you will fix emphasis-only lines by hand (for example ADR ratification
notes). Review diffs after MD029 list renumbering; restore real step sequences when the list is not
style `1/1/1`.

**Excluded from lint** (documented in the test module): `AGENTS.md`, `skills/**` (runtime `SKILL.md`
hash stability, ADR-0007), `docs/plans/evidence/**` (verbatim records), and `docs/adr/ADR-0000` through
`ADR-0010` (legacy Accepted ADRs change only by amendment). Everything else that is git-tracked
`*.md` / `*.mdc` is in scope.

Root **`.markdownlint.jsonc`** only quiets editor plugins (LazyVim/markdownlint); it is not the CI
gate. Workflow wiring for GitHub Actions waits on #265 (dev repo issues #265)
(operator gate approval).

## Architecture decision records (English only)

ADR bodies are not translated. Index:

| Resource                       | Link                                                                                             |
| --------                       | ----                                                                                             |
| ADR index                      | [adr/README.md](adr/README.md)                                                                   |
| Bilingual policy (this effort) | [adr/ADR-0011-documentation-policy-bilingual.md](adr/ADR-0011-documentation-policy-bilingual.md) |
