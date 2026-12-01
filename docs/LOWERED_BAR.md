# Lowered-bar detector

**Português (Brasil):** [LOWERED_BAR.pt_BR.md](LOWERED_BAR.pt_BR.md)

Opt-in and advisory. `KP_LOWERED_BAR=1` turns it on. It is not a stage of
`scripts/check-all.sh` and it does not change an exit code.

The label rule is `LabelCriterion` in `go/kploweredbar/detect.go`. The
scoreboard's labeled set is the two fixtures in the test. Measuring that
rule on the merged PR history of this repository moved to
[#436](https://github.com/FabioLeitao/keen-platypus-share/issues/436). The detector
stays opt-in.

```bash
go test ./go/kploweredbar
```
