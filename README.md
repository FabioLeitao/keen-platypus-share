# Keen Platypus

**A DevSecOps sidecar for code review, authorized recon and security reporting, built to work with whatever LLM you already use.**

Keen Platypus (KP) wraps an AI coding harness (BYO-LLM; local or hosted models) with deterministic checks around it:
a phased code-review pipeline, a baseline and validation layer that decides what counts as a finding, redaction of secrets before anything leaves the machine, and exports for different readers (developer, PMO, CISO).
The model proposes; the tooling measures, validates and keeps the receipts.

> **Status:** active development, published as a read-mostly snapshot. It is not a polished release, and some modules do not build from a clean clone yet (see [SHARE_NOTICE.md](SHARE_NOTICE.md)).

## What is in here
- `go/`: the command-line tools (review prep, baseline, redaction, license check, recon, striker, receipts).
- `fpc/`: the Free Pascal parts (phased review, doctor, recon export).
- `rust/`: small Rust helpers (build stamp, notifiers, OpenTelemetry).
- `tui/`: the terminal UI.
- `skills/`, `rules/`, `schemas/`, `templates/`: the agent skills, Semgrep rules and contracts the tools share.
- `tests/`: Bats, Go, Rust and Python tests.
- `docs/adr/`: the architecture decisions, written as the project went.

## Where to start
- [QUICKSTART.md](QUICKSTART.md) and [SETUP.md](SETUP.md) for running it.
- [docs/OVERVIEW.md](docs/OVERVIEW.md) for the full original project README (mission model, architecture).
- [docs/adr/](docs/adr/) for why things are the way they are.

Português: [README.pt_BR.md](README.pt_BR.md).

## Honest limits
- The detection and review results are evidence for a human to judge, not a verdict.
- Performance and quality claims are only the ones backed by an artifact in the repository; anything else is a hypothesis.
- Report security problems privately (see [SECURITY.md](SECURITY.md)).

License: Apache-2.0 ([LICENSE](LICENSE), [NOTICE](NOTICE)). Author: Fabio Tavares Leitão.
