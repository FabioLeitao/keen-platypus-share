# Detector de barra rebaixada

**English:** [LOWERED_BAR.md](LOWERED_BAR.md)

Opt-in e consultivo. `KP_LOWERED_BAR=1` liga. Não é estágio do
`scripts/check-all.sh` e não muda código de saída.

A regra do rótulo é `LabelCriterion` em `go/kploweredbar/detect.go`. O
conjunto rotulado do placar são as duas fixtures do teste. A medição dessa
regra no histórico de PRs mergeadas deste repositório migrou para a
[#436](https://github.com/FabioLeitao/keen-platypus-share/issues/436). O detector
segue opt-in.

```bash
go test ./go/kploweredbar
```
