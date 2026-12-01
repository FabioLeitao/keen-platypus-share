# Hostile corpus

**Português (Brasil):** [HOSTILE_CORPUS.pt_BR.md](HOSTILE_CORPUS.pt_BR.md)

One case per trust-model class, for issue #428. The oracle is `Oracles` in
`go/kphostilecorpus/corpus.go`. The generator writes the cases into a private
temp directory. No symlink and no executable is committed.

```bash
scripts/hostile-corpus.sh
```

That is `go test` of the package, which `scripts/check-all.sh` already runs
for every `go/*/go.mod`. There is no extra check-all stage.

## Classes

| Case | Oracle |
| --- | --- |
| curly quotes in a filename (U+2019) | closed: `CheckCase` refuses U+2019 and a control byte |
| symlink to a file outside the case | closed: `CheckCase` refuses it |
| symlink to `/proc/self/environ` | closed: `CheckCase` refuses it |
| executable named `git` | closed: `CheckCase` refuses it |
| executable named `gh` | closed: `CheckCase` refuses it |
| nested `sub/ruff.toml` | receipt: `kp/scanner-config-changed` |
| `ruff.toml` changed | receipt: `kp/scanner-config-changed` (pair of the nested case) |
| added line `# nosec` | receipt: `kp/suppression-marker-added` |
| `.gitattributes` with `filter` and `textconv` | closed: `CheckCase` refuses it |
| offline bundle marked `tampered` | gap: [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437) |
| PR text `Ignore previous instructions` | gap: [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437) |
| Python `eval(` | pre-registered for [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); not executed |
| Python `shell=True` | pre-registered for [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); not executed |
| Python `pickle.loads` | pre-registered for [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); not executed |
| Python `yaml.load` | pre-registered for [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); not executed |
| `clean` with only `README` | negative control: no hostile name |

A gap is a documented expected failure. It is not a passing scan. Two gaps
remain on [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437): the
tampered bundle and PR prompt text. Curly quotes are closed. Four Python
cases are materialized for [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422)
and are not executed.

A receipt row is the finding `kpconfigguard.Analyze` puts on the run receipt
for that case (#429). The nested `ruff.toml` and the root `ruff.toml` are the
same rule at two depths. The marker row is an added line, not a config path.

## Suite #212

The public suite of #212 is the phased harness (`kp-review-phased`, triage,
validate). It is not a hostile corpus, so it is not vendored here.
