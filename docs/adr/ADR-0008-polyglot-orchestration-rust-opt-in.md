# ADR 0008 — Polyglot orchestration layer; Rust opt-in, evidence-gated per component

- **Status:** Accepted
- **Date (UTC):** 2026-09-15
- **Authors:** Fabio Leitao
- **Deciders:** Fabio Leitao

## Status history

- **2026-09-15:** Proposed by an agent, following a live discussion with the operator
  (keen-platypus#76 investigation, same day). Acceptance is the operator's call, not recorded
  here by an agent (UMADR "U = Human-in-the-Loop").
- **2026-09-15:** Accepted — explicit operator ratification ("Adr aprovada, pode marcar como
  aceita, qq coisa pode ser editada depois"), same day as proposal.
- **2026-09-15:** **Amendment proposed by an agent, pending separate operator ratification** —
  the original Decision below covered only new deterministic components (e.g. Stage 4.5's
  Layer C). The operator corrected this scope as too narrow: existing `bin/kp-*` bash scripts
  are also in scope for eventual rewrite, not just new code. Explicit correction on the reason
  (an agent first framed this as tamper-detection/integrity, which is wrong): the real reason is
  **bash's fragility as an execution model itself** — word-splitting, quoting, IFS, injection —
  none of which a file hash or checksum fixes, because none of it is file tampering; it is
  behavior of the interpreter on every run, even with an unmodified, trusted script. This is the
  same property the argv-safety test (`bad target with spaces`) has been checking for every
  language in #76 since the very first spike. See Decision item 5 below for the amended scope.
- **2026-09-15:** Item 5 ratified — explicit operator order ("Arrume a adr logo! E comecem os
  rewrites porra!") following PR #122's merge. Existing `bin/kp-*` bash scripts are confirmed
  in scope for rewrite, same authority as the rest of this ADR.
- **2026-09-15:** **Item 3 (Rust not adopted) narrowed by real, measured evidence — pending
  ratification.** While rewriting `kp-notify-webhook` in all three of FPC, Go, and Rust to
  compare for real (operator: "Nao estamos poupando tempo algum sem ter medido de fato" / "Fpc e
  Go e Rust! ... Duvida q eu oessa em NASM?"), found: FPC's HTTPS support (`opensslsockets`)
  cannot be statically linked at all — `-Xt` fails at link time (`undefined reference to
  '_DYNAMIC'`), a structural conflict between its `dlopen`-based OpenSSL binding and static
  linking, not a missing flag. Go achieves genuine static+HTTPS via `CGO_ENABLED=0` (the
  toolchain's own documented path, confirmed working). **Rust, built for the
  `x86_64-unknown-linux-musl` target with the `rustls` crate (pure-Rust TLS, zero OpenSSL
  dependency), produced a genuinely static binary with real HTTPS working — `ldd` reports
  "statically linked", no flag beyond the target triple.** All three passed the same 4 real
  behavioral tests (missing config, invalid scheme, empty message, real HTTPS delivery to
  `httpbin.org`) with identical exit codes. Real costs measured, not assumed: Rust's build took
  37s cold (18s incremental) versus ~1s for FPC/Go — the well-known compile-time cost is real,
  confirmed here, not a surprise. See Decision item 3 (amended) and
  `docs/plans/PLAN_KP_MULTILANG_REWRITE.md` for the full comparison table.
- **2026-09-15:** Item 3's narrowing ratified — explicit operator confirmation ("Esse
  especificamente em rust! O q mais fizer sentido pra go, em go, e os escolhidos fpc, fpc… tui
  go + buttertea (ainda com latitude) e python fino ao redor de tudo para pipx"), confirming the
  whole allocation at once: `kp-notify-webhook` → Rust, Go/FPC per the evidence-based split in
  item 2, TUI stays Go+Bubbletea (latitude's track, unaffected by this ADR), Python stays the
  thin pipx entry-point skin.

## Context

Issue #76 spiked and evaluated 10+ languages as candidates for KP's deterministic
orchestration/glue layer (calling existing `bin/kp-*` scripts, and any new mechanical
validation such as Stage 4.5's Layer C — see ADR-0006), on real, reproduced evidence (target
validation, argv-safety, static-binary distribution, documented cross-platform reach): FPC,
Nim, D (ldc2/gdc), Ada, Go, Rust, Zig, Odin, OCaml, Crystal, plus lighter looks at Swift and
Perl. Full evidence trail lives in #76, not restated here (same discipline as ADR-0007: an ADR
references evidence, it does not embed it).

Two principles the operator stated explicitly during that discussion motivate this ADR:

1. **KP does not need one orchestration language.** The project's own identity is intentionally
   composite (platypus: parts of several animals) — each pipeline step may use whichever
   language fits it best. This is the same principle AGENTS.md already enforces for the
   harness ("KP defines mission, evidence, doctrine; the harness supplies session, model,
   capabilities" — keen-platypus#50) applied one layer down, to implementation language.
2. **Rust's real technical merit (memory safety, portability) is not in question — its
   practical fit for THIS operator, who maintains this code, is.** The operator has deep,
   decades-old fluency in Pascal (QBasic → Turbo Pascal 7 → Borland Pascal 7 OOP → Delphi →
   Lazarus/FPC — he reasons algorithmically in Pascal before translating to anything else) and
   explicitly reports frustration with Rust's `async` I/O specifically — not the borrow checker
   or ownership, which he has mastered. `async` (`Pin`, `Send`/`Sync`, executors) is a
   well-documented hard corner of Rust even for experienced users, not a personal shortcoming.

## Decision

1. **No single orchestration language is mandated.** Different KP components may use different
   languages, chosen per-component on real fit — consistent with the harness-agnostic principle
   already in AGENTS.md.
2. **For now, two languages suffice for the "cérebro" layer, plus the existing Python entry
   point skin:**
   - **Go** — where Go's real, evidence-backed advantages apply: `regexp`'s RE2 engine (no
     ReDoS risk — relevant for a security tool matching patterns against untrusted scan output,
     e.g. Stage 4.5's Layer C), goroutines/channels for fan-out orchestration, and existing
     adjacency to the TUI (Go + Bubbletea, PR #107/#112/#117 — a minor convenience factor, not
     a forcing one per the operator's own correction during #76).
   - **FPC** — where operator-maintainability and zero-API-churn stability matter most: FPC has
     had no breaking-API incidents in this investigation (unlike Zig, which broke 3 times in one
     evening of testing), and is the operator's own deepest algorithmic-thinking language.
   - **Python** stays exactly as already planned in `docs/plans/PLAN_KEEN_PLATYPUS_ROADMAP.md`
     (layer 1: a thin `pipx`-installable entry-point wrapper only, never orchestration logic).
3. **Rust adoption is narrow and evidence-gated, not blanket.** For components that hand-parse
   raw/untrusted bytes directly (memory-safety's core case), the original reconsideration trigger
   (item 4) still governs. **For components that need real HTTPS with a genuinely static
   binary and zero runtime library dependency, Rust (via the `x86_64-unknown-linux-musl` target
   and the `rustls` crate) is the only one of FPC/Go/Rust that achieves this without a structural
   workaround** — measured directly on `kp-notify-webhook` (Status history, 2026-09-15): FPC's
   OpenSSL binding cannot link statically at all; Go needs `CGO_ENABLED=0` (works, but is a
   flag to remember); Rust+musl+rustls is static "out of the box" for this exact shape of
   component. Real cost: ~35s longer cold build than FPC/Go — a known, now-confirmed tradeoff,
   not a surprise. Use Rust for KP's HTTPS-facing components on this evidence; Go/FPC remain the
   default for everything else per item 2.
4. **Reconsideration trigger, explicit and narrow (item 3's first case):** if KP ever needs to
   hand-parse a binary protocol or an untrusted/adversarial file format directly — instead of
   delegating to an existing tool the way every current stage does — Rust's memory-safety
   guarantee becomes a real, weighable argument, on that component specifically, not a blanket
   adoption. (Item 3's second case — genuine static+HTTPS — is no longer a future trigger; it is
   confirmed, current evidence as of 2026-09-15.)
5. **Existing `bin/kp-*` scripts are in scope for rewrite, ratified (Status history,
   2026-09-15).** This decision is not limited to new deterministic components.
   The existing `bin/kp-*` bash scripts (`kp-recon`, `kp-vuln-scan`, `kp-cve-lookup`, `kp-redact`,
   `kp-health`, `kp-harness-setup`, and the rest) are also in scope for eventual rewrite into Go
   and/or FPC, per-component, on the same criteria as item 2. The reason is **not** file
   integrity or tamper-detection — a hash/checksum already solves that without touching a single
   line of code. The reason is that bash's interpreter model itself is fragile in ways a compiled
   language with a typed argv array structurally avoids: word-splitting, quoting, `IFS`
   manipulation, and injection are all properties of *how bash executes*, present on every run of
   an unmodified, fully-trusted script — not a corruption a hash could ever catch. This is the
   exact property the argv-safety test (`bad target with spaces`) has checked for every language
   candidate in #76 since its very first spike. No sequencing/priority order for the rewrite is
   decided here; that is a separate follow-up.

## Consequences

- **Positive:** Avoids paying Rust's learning-curve cost before there is a concrete need for
  what it uniquely buys; keeps the maintainer (the operator) able to read and modify every
  component without translation friction; leaves the door open, precisely, rather than
  foreclosing Rust forever.
- **Negative / accepted:** If the trigger condition fires later, that component may need
  rewriting into Rust rather than having been "future-proofed" in advance — accepted, since
  building in Rust today for a need that does not yet exist is the premature-complexity failure
  mode this ADR exists to avoid.
- **Item 5 (amended scope), if ratified:** rewriting the existing `bin/kp-*` scripts is real,
  non-trivial work across a working, tested codebase — every rewritten script needs the same
  bats coverage the bash version has today before it can replace it, not just visual parity.
  Positive side: real, evidence-backed argv-safety across the whole pipeline (not just new code),
  consistent with the exact property this entire #76 investigation has tested since its first
  spike.

## References

- Issue [#76](https://github.com/FabioLeitao/keen-platypus-share/issues/76) — full evidence trail:
  language tests, the FPC/Nim/Go decision matrix, and the Rust learning-curve discussion this
  ADR records the outcome of.
- [ADR-0006](ADR-0006-validation-agent-stage-4-5.md) — Stage 4.5 (Layer C mechanical / Layer A
  LLM), the concrete near-term consumer of this orchestration-language decision.
- [ADR-0007](ADR-0007-runtime-docs-english-only.md) — same family of decision (no single tool/
  format mandate, applied to a different axis).
- `docs/plans/PLAN_KEEN_PLATYPUS_ROADMAP.md` — the pre-existing 3-layer architecture (Python
  entry point / TUI / cérebro) this ADR fills in the language choice for.
- `AGENTS.md` — harness-agnostic rule (keen-platypus#50), the principle this ADR extends to
  implementation language.
- `docs/plans/PLAN_KP_MULTILANG_REWRITE.md` — per-script language allocation, rewrite status,
  and the full real (not spiked) FPC/Go/Rust comparison data for `kp-notify-webhook` and
  `kp-recon`, the two components rewritten and tested so far under this ADR.
