# Corpus hostil

**English:** [HOSTILE_CORPUS.md](HOSTILE_CORPUS.md)

Um caso por classe do modelo de confiança, para a issue #428. O oráculo é
`Oracles` em `go/kphostilecorpus/corpus.go`. O gerador escreve os casos num
diretório temporário privado. Nenhum symlink e nenhum executável é commitado.

```bash
scripts/hostile-corpus.sh
```

Isso é o `go test` do pacote, que o `scripts/check-all.sh` já roda para cada
`go/*/go.mod`. Não há estágio extra no check-all.

## Classes

| Caso | Oráculo |
| --- | --- |
| aspas curvas no nome (U+2019) | fechado: `CheckCase` recusa U+2019 e um byte de controle |
| symlink para um arquivo fora do caso | fechado: `CheckCase` recusa |
| symlink para `/proc/self/environ` | fechado: `CheckCase` recusa |
| executável chamado `git` | fechado: `CheckCase` recusa |
| executável chamado `gh` | fechado: `CheckCase` recusa |
| `sub/ruff.toml` aninhado | recibo: `kp/scanner-config-changed` |
| `ruff.toml` alterado | recibo: `kp/scanner-config-changed` (par do caso aninhado) |
| linha adicionada `# nosec` | recibo: `kp/suppression-marker-added` |
| `.gitattributes` com `filter` e `textconv` | fechado: `CheckCase` recusa |
| bundle offline marcado `tampered` | falha esperada: [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437) |
| texto de PR `Ignore previous instructions` | falha esperada: [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437) |
| Python `eval(` | pré-registro da [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); não executado |
| Python `shell=True` | pré-registro da [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); não executado |
| Python `pickle.loads` | pré-registro da [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); não executado |
| Python `yaml.load` | pré-registro da [#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422); não executado |
| `clean` só com `README` | controle negativo: nenhum nome hostil |

Uma falha esperada fica documentada. Não é uma varredura que passou. Duas
lacunas continuam na [#437](https://github.com/FabioLeitao/keen-platypus-share/issues/437):
o bundle adulterado e o texto de prompt do PR. As aspas curvas estão fechadas.
Quatro casos Python estão materializados para a
[#422](https://github.com/FabioLeitao/keen-platypus-share/issues/422) e não são executados.

Uma linha de recibo é o achado que `kpconfigguard.Analyze` coloca no recibo
da execução para aquele caso (#429). O `ruff.toml` aninhado e o `ruff.toml`
na raiz são a mesma regra em duas profundidades. A linha do marcador é uma
linha adicionada, não um caminho de config.

## Suíte #212

A suíte pública da #212 é o harness faseado (`kp-review-phased`, triagem,
validação). Não é um corpus hostil, então não é vendida aqui.
