# kp-otel (Rust)

Faithful rewrite of `bin/kp-otel` per ADR-0008 and issue #180. Same HTTPS+static
profile as `kp-notify-webhook`: **rustls** + `x86_64-unknown-linux-musl`, blocking
`reqwest`, no async runtime. Language decision reuses the webhook bake-off; this
crate does not re-run that spike.

`bin/kp-otel` is a Python dispatcher (#138). Mission logic lives here.

## Test / build

```bash
cd rust/kp-otel
cargo test
cargo build --release --target x86_64-unknown-linux-musl
```

## Contract (same as bash)

| Situation                                                                             | Exit                                                |
| ---------                                                                             | ----                                                |
| `-h` / `--help`                                                                       | 0                                                   |
| missing `--` command / unknown option                                                 | 2                                                   |
| missing or non-http(s) endpoint; invalid `KP_SCAN_ID`; openlit missing when requested | 3                                                   |
| wrapped command                                                                       | that command's exit (export failure is stderr only) |
