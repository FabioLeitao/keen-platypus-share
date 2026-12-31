# Code-security repository inventory (v1)

**Português (Brasil):** [INVENTORY_SCHEMA.pt_BR.md](INVENTORY_SCHEMA.pt_BR.md)

This page describes the JSON contract for `kp-inventory` output, enforced by
`schemas/kp-inventory.v1.schema.json` and the Go library `go/kp-inventory`. Run
`kp-inventory <repo-root>` to emit one canonical JSON document on stdout (see `kp-inventory(1)`).

`kp-inventory` is **not** network `kp-recon` (host/port Stage 1). It walks a checkout read-only:
no `git`, no builds, no hooks, and no execution of binaries from the target tree.

## Top-level fields

| Field | Meaning |
| --- | --- |
| `schema_version` | Must be `"1"`. |
| `tree` | Repo-relative evidence only (paths, manifests, IaC hints, scan counters). |
| `signals[]` | Stable facts for tool planning (`id`, `category`, sorted `paths`). |
| `host_tools[]` | Allowlisted KP adapters on the **host** PATH (`LookPath` + `--version` only). |
| `limits` | Provisional caps applied during the walk (see below). |
| `digest_tree_signals` | SHA-256 hex of canonical JSON over `tree` + `signals` (host-independent). |
| `digest_host_tools` | SHA-256 hex of canonical JSON over sorted `host_tools`. |

Receipt v1 may store `inventory_digest` as an optional field matching `digest_tree_signals`
(additive; existing receipt goldens unchanged). Host availability stays in `digest_host_tools`.
When `tree.scan.truncated` is true, `tree.scan.truncation_reasons` lists `file_bytes`, `file_count`, or both, and receipt writers set `inventory_truncated` plus `inventory_truncation` (see `go/kp-inventory/receipt.go`). A large file sets `file_bytes` and the walk continues. `file_count` stops the walk.

## Walk limits (provisional)

Defined as named constants in `go/kp-inventory/limits.go` (operator may tune later):

| Constant | Current value | Role |
| --- | --- | --- |
| `MaxFileReadBytes` | 65536 (64 KiB) | Max bytes read per regular file for sniffing. |
| `MaxWalkFiles` | 50000 | Max regular files counted before truncation. |

## Host tool allowlist

`host_tools[]` includes **every** name in `AllHostToolNames` (sorted), each with `available` and a
normalized `version` string when the adapter responds to `--version` on the host.

Names are parity-checked against `schemas/kp-inventory.v1.schema.json` (`host_tool_name` enum).

## Determinism and testing

Same committed tree ⇒ same `digest_tree_signals` on any machine. `host_tools` may differ by host;
compare `digest_host_tools` only when the environment is controlled.

Hermetic tests and golden fixtures set `KP_INVENTORY_HERMETIC_HOST=1` so every allowlisted tool is
reported unavailable with an empty version (stable bytes for CI).

## Signal categories

| Category | Examples |
| --- | --- |
| `language` | `lang.go`, `lang.python` |
| `manifest` | `manifest.go.mod`, `manifest.package.json` |
| `lockfile` | `lockfile.go.sum` |
| `framework` | Evidence-only hints (no CVE inference) |
| `build` | `build.makefile`, `build.maven` |
| `iac` | `iac.dockerfile`, `iac.terraform` |
| `ci` | `ci.github_actions` |
| `boundary` | `vendor`, `node_modules`, generated paths |

## Language detection and declared gaps (#442)

- **Clojure:** `deps.edn`, `project.clj`, `bb.edn`, and `shadow-cljs.edn` emit `lang.clojure` with the
  manifest path. `deps.edn` also emits `build.clojure_cli`, and `project.clj` emits `build.leiningen`.
- **Gradle:** a Gradle manifest emits `build.gradle`, not a language. It supports `lang.java` only when
  its directory subtree has `.java` source, and `lang.kotlin` only when it has `.kt` or `.kts` source.
  A `*.gradle.kts` file is a build script, not source. `pom.xml` still emits `lang.java`.
- **Dockerfiles:** `Dockerfile`, `*.dockerfile`, and `Dockerfile.<suffix>` emit `iac.dockerfile`
  (`Dockerfile.dockerignore` does not). `Containerfile` is not detected.

**Declared gaps.** When source files of a language are seen by extension but nothing emits that
language's signal, `tree.boundaries[]` gets one entry with `kind` `undetected_language.<id>` and the
first path in sorted order as a sample. This covers languages with no detector (Swift, Dart, C, C++)
and known ones without a manifest (Python files and no `pyproject.toml`). The entry **never** becomes a
signal and never plans an adapter. Ambiguous extensions such as `.h` and `.m` are not reported.

`boundaries[].kind` was already an open string, so documents with these entries still validate against
earlier copies of the v1 schema. `digest_tree_signals` changes for trees that contain such files.

## Related

- Run receipt contract: [RECEIPT_SCHEMA.md](RECEIPT_SCHEMA.md)
- Adapter list and coverage semantics: [CODE_SECURITY_ADAPTERS.md](CODE_SECURITY_ADAPTERS.md)
- Mission design: `docs/adr/ADR-0013-code-security-mission-design.md`
