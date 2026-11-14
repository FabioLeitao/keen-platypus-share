# kp-recon (Go)

Faithful rewrite of `bin/kp-recon` (bash) per ADR-0008 and
`docs/plans/PLAN_KP_MULTILANG_REWRITE.md`. Go is used because target validation
runs a regex against operator-supplied text; Go's `regexp` is RE2 (no ReDoS).

The bash script remains the production CLI until the operator decides to switch.
This crate coexists; it does **not** replace `bin/kp-recon`.

Stage 1 also runs an **RDAP** probe (issue #165) via Go `net/http` + `crypto/tls`
(stdlib only). IANA bootstrap, then the authoritative RDAP server. Loopback and
RFC1918 targets skip RDAP. WHOIS-text fallback is not linked: the live RIR /
ccTLD / gTLD registries used in tests all speak RDAP.

## Build / test

```bash
cd go/kp-recon
go test ./...
go vet ./...
go build -o kp-recon .
```

No CGO. The binary now includes `net/http` for RDAP (HTTPS). `kp-notify-webhook`
remains the musl/rustls static+HTTPS component; this probe uses the Go toolchain TLS stack.

## Behaviour

Same target rules, stderr messages, exit 1 on reject, fail-closed `kp-redact`
lookup (`PATH`, then sibling of the binary, then `../../bin/kp-redact` when
running from this directory layout), and:

`timeout ${KP_RECON_NMAP_TIMEOUT:-60}s nmap -sV --open --script "default and safe"`

Before nmap, `runRDAP` queries public RDAP (IANA bootstrap) for a single
hostname or IPv4. `KP_RECON_RDAP=0` skips it; `KP_RECON_RDAP_TIMEOUT` (seconds,
default **15**). Private/loopback addresses are skipped.

`KP_ZERO_RECON_NMAP_TIMEOUT` still works and prints the deprecation warning.
