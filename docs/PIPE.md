# Operator pipe — Quati → Lynx → Keen Platypus

**Português (Brasil):** [PIPE.pt_BR.md](PIPE.pt_BR.md)

**Issue:** keen-platypus#189 (dev repo issues #189) · **Bug fix:** #259 (dev repo issues #259) (`kp-lynx-query` stdout vs stderr)

One fail-closed path. Quati is an adapter. Lynx is the index. Keen Platypus queries that index and keeps Stage 5 opt-in.

## 1. One-screen flow

```text
JSONL {excerpt, id|path}
|
        v
kp-redact  (before any index write)
|
        v
latent-lynx --input <jsonl> --db <file> --embedder mock
|
        v
latent-lynx --query "..." --db <file> --top-k N --embedder mock
|
        v
kp-lynx-query --query "..."     (KP_LYNX_DB=<same file>)
|
        v
Stage 5 / kp-deep-test          (opt-in; not started by a Lynx hit)
```

## 2. Fail-closed order

Redact first. `kp-redact` is stdin to stdout. An excerpt that still contains a secret does not get indexed. A PII row inside the sqlite-vec file is a local leak; air-gap does not delete it.

If redact, index, or query fails, stop. Do not point Lynx at the unredacted file and continue.

## 3. I/O contract

`latent-lynx --query` prints one JSON object on **stdout**: `contract_version` `1.0.0`, `kind` `lynx_query_hits`, and a `hits` array. Each hit carries `locator.path` and `distance`. Diagnostics (for example `lynx: query mode …`) go to **stderr**; `kp-lynx-query` parses stdout only (#259 (dev repo issues #259)).

Each hit object needs `path` and `distance`. `kp-lynx-query` keeps those two fields and wraps them:

```json
{"available": true, "hits": [{"path": "notes/ssh.md", "distance": 15.39}]}
```

`--top-k` defaults inside `kp-lynx-query` when omitted (the flag is optional; the value must be an integer greater than zero).

Empty hit list, query succeeded: `available` is true and `hits` is `[]`. Exit 0.

`pwsh` or `latent-lynx` missing, or the query command failed: stdout is still JSON, `available` is false, `reason` explains it (stderr may be appended for diagnostics), `hits` is `[]`. Exit 0. That is the embedded fallback, not a request to invent hits.

The TUI (`tui/lynx_query.go`, `formatLynxRecommendationBlock`) returns an empty string, and prints no warning, when `available` is false or when `hits` is empty. A missing `kp-lynx-query` binary and a successful query with no hits look the same on screen.

A latent-lynx build from before the query envelope (`c919a8a`) prints a bare JSON array. `kp-lynx-query` then returns `available: false`. Current builds print the object (`contract_version` `1.0.0`, `kind` `lynx_query_hits`); that envelope landed in latent-lynx `c919a8a`.

`KP_LYNX_DB` selects the database file. Unset, the tool uses `~/.cache/kp-lynx/kp.db`. If that file is missing, `kp-lynx-query` tries to build it (Quati JSONL via `pwsh`, then `latent-lynx --input`). `--reindex` forces that rebuild. A database you already built with the commands below is queried as-is when the file exists and `--reindex` is absent.

Embedder: `KP_LYNX_EMBEDDER`, default `mock`, which is not semantic (`kp-lynx-query` says so on stderr). `candle` is semantic and requires `KP_LYNX_MODEL_DIR`, a local model directory that is never downloaded, and a `latent-lynx` built with `--features candle`. A missing directory gives `available: false` before `latent-lynx` runs, and the existing index stays. `kp-striker` reads the same two variables when it indexes its report.

The JSON also has `embedder` and `semantic` (true only for `candle`). It is ASCII: an accented character leaves as a `\uXXXX` escape.

## 4. Minimum reproduction

Requires `kp-redact`, `latent-lynx` on `PATH` or `KP_LYNX_BIN`, and `kp-lynx-query`. No Maestro, no Vicuna, no Zero.

Input must follow the **Quati/Lynx file record** shape (`type`, `relPath`, `excerptStatus`, `excerpt`). Without `"type":"file"` and `"excerptStatus":"EXCERPT_OK"`, latent-lynx skips the row (`skip (non-file type)`) and exits 2 (#259 (dev repo issues #259)).

```bash
mkdir -p /tmp/kp-pipe && cd /tmp/kp-pipe
printf '%s\n' \
  '{"type":"file","relPath":"notes/ssh.md","fullName":"/tmp/kp-pipe/notes/ssh.md","excerptStatus":"EXCERPT_OK","excerpt":"OpenSSH 9.6 on port 22"}' \
  > corpus.jsonl
kp-redact < corpus.jsonl > corpus.redacted.jsonl
export KP_LYNX_EMBEDDER=mock
latent-lynx --input corpus.redacted.jsonl --db ./lynx.db --embedder mock
# stderr (example): lynx: embedder=mock-sha256-384 db=./lynx.db
# stderr (example): lynx: done accepted=1 stored=1
latent-lynx --query "OpenSSH" --db ./lynx.db --top-k 3 --embedder mock 2>/dev/null
# stdout (measured 2026-10-06, latent-lynx bc77a56, envelope from c919a8a, mock embedder):
#   {"contract_version":"1.0.0","kind":"lynx_query_hits","hits":[{"id":"notes/ssh.md","excerpt":"OpenSSH 9.6 on port 22","locator":{"path":"notes/ssh.md","chunk_index":0},"score":0.061013876465077894,"distance":15.389714241027832,"chunk_index":0}]}
KP_LYNX_DB=./lynx.db KP_LYNX_BIN=latent-lynx kp-lynx-query --query "OpenSSH" --top-k 3
# stdout (same run, before the `embedder` and `semantic` fields; line breaks removed):
#   {"available":true,"hits":[{"path":"notes/ssh.md","distance":15.389714241027832,"excerpt":"OpenSSH 9.6 on port 22","score":0.061013876465077894}]}
```

Recorded on 2026-10-06 against **latent-lynx** `bc77a566f2b94331494e9cad5aeddf055b7795f8` (the `lynx_query_hits` envelope landed in `c919a8a`). The embedder was **mock**, not candle. `latent-lynx --help` remains the flag reference for the binary you built.

## 5. Outside this pipe

- **[Data Boar](https://github.com/DataBoar/data-boar)** classifies findings. It is not this retrieval index. Product docs live in that repo's USAGE.
- **[Sage Remora](https://github.com/DataBoar/sage-remora)**, **[License Studio](https://github.com/DataBoar/license-studio)**, and **[attestation](https://github.com/DataBoar/homing-robin)** sidecars decide identity and grants. They do not index excerpts. See `kp-license-check(1)`.
- **[nuclei](https://github.com/projectdiscovery/nuclei)** template scan and **[nmap](https://nmap.org/)** recon are other legs (`kp-template-scan`, `kp-recon`). They do not write the Lynx database.

See also: [`docs/USAGE.md`](USAGE.md) (`kp-redact`, `kp-lynx-query`, `kp-deep-test`).

## Done when (issue #189)

| Criterion                                                        | Status                                                                                                             |
| ---                                                              | ---                                                                                                                |
| README links `PIPE.md`                                           | Done (see repo README optional-layers section)                                                                     |
| §4 fixture uses real Quati/Lynx JSONL shape                      | Done (this file, 2026-09-26)                                                                                       |
| §4 executed end-to-end with real `latent-lynx` + `kp-lynx-query` | **Done** on 2026-10-06 — mock embedder; index stderr `lynx: done accepted=1 stored=1`; query envelope and `kp-lynx-query` hit as in §4 (`bc77a56`) |
| Operator reproduces from PIPE + Lynx `--help` alone              | **Not verified by CI** — depends on local Lynx build                                                               |
| Candle / non-mock embedder path                                  | **Not tested** in this pass                                                                                        |
| Full `./scripts/check-all.sh` on docs-only slice                 | Driver runs at epic end                                                                                            |
