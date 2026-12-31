# ADR 0026 — Finding identity and SDK contract versions at the KP edges

- **Status:** Proposed
- **Date (UTC):** 2026-12-30
- **Authors:** jcode (keen-platypus), at the operator's request
- **Deciders:** operador

## Status history

- **2026-12-30:** Proposed — issues #399 (dev repo issues #399) and
  #468 (dev repo issues #468). Only decision 1 has code in this epic.

## Context

The SDK moved the L1 manifest from 1.0.0 to 1.1.0, adding one optional field. The Data Boar pinned 1.1.0
on 2026-12-10. The KP adapter compared the version with one constant, so it refused every manifest from the
current Data Boar. No test failed, because all fixtures still said 1.0.0.

Separately, the SDK `security_finding` schema requires a stable `finding_id`, and `kp-finding.v1` has none.
The KP already computes a stable fingerprint for `kp-baseline` from tool, rule and path. It is not enough
as an identity: two findings of the same rule in the same file share it.

## Decision

1. A consumer keeps an explicit list of contract versions that someone reviewed. An unknown version is
   refused with the value received and the list. There is no range and no "same major" rule.
2. The KP creates `finding_id` in the exporter to the SDK envelope, not in the scanners. `kp-finding.v1`
   does not change for this.
3. The id is `kp-` plus the `kp-baseline` fingerprint, plus an ordinal when the fingerprint repeats in the
   run. The ordinal follows line order. The envelope carries the snapshot commit, so a reader knows that an
   ordinal is only comparable within one snapshot.
4. Coverage and verdict stay in the receipt. An export of an incomplete run says so; it never looks like a
   clean run.
5. The KP does not write a second envelope. A field with no place in the SDK schema becomes an issue in
   the SDK repository.

## Consequences

- An SDK bump needs a small reviewed change here. In exchange, a new schema is never read by accident.
- An id with an ordinal can move when a finding above it disappears. A Ferret verdict is therefore valid for
  one snapshot. A tool-specific sub-key would remove this limit, and is future work.
- Decision 3 needs a place for the snapshot in the SDK envelope. The current schema has none and refuses
  extra fields, so the exporter waits for that answer from the SDK.

## References

- [PLAN_KP_SDK_ENVELOPE_ADOPTION](../plans/PLAN_KP_SDK_ENVELOPE_ADOPTION.md)
- `go/kp-baseline/fingerprint.go`, `go/kpprivacy/l1.go`, `schemas/kp-finding.v1.schema.json`
- Data Boar SDK `schema/security_finding.schema.json` and `docs/spec/SDK_CONTRACT.md`
