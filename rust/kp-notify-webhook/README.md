# kp-notify-webhook (Rust)

Faithful rewrite of `bin/kp-notify-webhook` per ADR-0008: this is the HTTPS-facing
component that needs a **genuinely static** binary. Measured evidence (same ADR /
plan): FPC cannot static-link OpenSSL; Go needs `CGO_ENABLED=0`; Rust on
`x86_64-unknown-linux-musl` with **rustls** is static without an extra CGO flag.

The bash script remains the production CLI until the operator switches. This crate
coexists; it does **not** replace `bin/kp-notify-webhook`.

TLS is **rustls** (pure Rust). There is **no async runtime** — `reqwest` blocking
client only (ADR-0008: avoid Rust `async` for this operator).

## Prerequisites (static Linux binary)

```bash
rustup target add x86_64-unknown-linux-musl
# Debian/Ubuntu: sudo apt install musl-tools
# Linker: x86_64-linux-musl-gcc on PATH (or configure .cargo/config.toml)
```

## Test / build

```bash
cd rust/kp-notify-webhook
cargo test
# live HTTPS (network):
cargo test -- --ignored --nocapture

cargo build --release --target x86_64-unknown-linux-musl
ldd target/x86_64-unknown-linux-musl/release/kp-notify-webhook
# expect: statically linked
```

## Contract (same as bash)

| Situation                                     | Exit |
| ---------                                     | ---- |
| empty message                                 | 2    |
| no / unreadable destinations                  | 3    |
| ≥1 destination failed (or non-http(s) scheme) | 1    |
| all http(s) destinations 2xx                  | 0    |

BYO credentials: `KP_WEBHOOK_URLS` or `KP_WEBHOOK_URLS_FILE`. Full URLs are never
logged — index + host only.
