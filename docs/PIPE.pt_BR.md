# Pipe do operador — Quati → Lynx → Keen Platypus

**English:** [PIPE.md](PIPE.md)

**Issue:** keen-platypus#189 (dev repo issues #189) · **Correção:** #259 (dev repo issues #259) (`kp-lynx-query` stdout vs stderr)

Um caminho fail-closed. Quati é adaptador. Lynx é o índice. O Keen Platypus consulta esse índice e mantém o Stage 5 opt-in.

## 1. Fluxo em uma tela

```text
JSONL {excerpt, id|path}
|
        v
kp-redact  (antes de qualquer gravação no índice)
|
        v
latent-lynx --input <jsonl> --db <arquivo> --embedder mock
|
        v
latent-lynx --query "..." --db <arquivo> --top-k N --embedder mock
|
        v
kp-lynx-query --query "..."     (KP_LYNX_DB=<mesmo arquivo>)
|
        v
Stage 5 / kp-deep-test          (opt-in; não dispara por hit do Lynx)
```

## 2. Ordem fail-closed

Redigir primeiro. `kp-redact` é stdin para stdout. Trecho que ainda contém segredo não entra no índice. Linha com PII dentro do sqlite-vec é vazamento local; air-gap não apaga isso.

Se redact, index ou query falhar, pare. Não aponte o Lynx para o arquivo sem redação e continue.

## 3. Contrato de E/S

`latent-lynx --query` imprime um objeto JSON no **stdout**: `contract_version` `1.0.0`, `kind` `lynx_query_hits` e um array `hits`. Cada hit traz `locator.path` e `distance`. Diagnóstico (por exemplo `lynx: query mode …`) vai para **stderr**; `kp-lynx-query` faz parse só do stdout (#259 (dev repo issues #259)).

Cada objeto de hit precisa de `path` e `distance`. `kp-lynx-query` mantém esses dois campos e envolve:

```json
{"available": true, "hits": [{"path": "notes/ssh.md", "distance": 15.39}]}
```

`--top-k` tem padrão dentro de `kp-lynx-query` quando omitido (flag opcional; valor inteiro maior que zero).

Lista de hits vazia com query ok: `available` true e `hits` `[]`. Exit 0.

`pwsh` ou `latent-lynx` ausente, ou comando de query falhou: stdout continua JSON, `available` false, `reason` explica (stderr pode ser anexado para diagnóstico), `hits` `[]`. Exit 0. É fallback embarcado, não pedido para inventar hits.

A TUI (`tui/lynx_query.go`, `formatLynxRecommendationBlock`) devolve string vazia, sem aviso, quando `available` é false ou quando `hits` está vazio. Binário `kp-lynx-query` ausente e query bem-sucedida sem hits aparecem iguais na tela.

Um build do latent-lynx anterior ao envelope de query (`c919a8a`) imprime um array JSON puro. `kp-lynx-query` devolve então `available: false`. Builds atuais imprimem o objeto (`contract_version` `1.0.0`, `kind` `lynx_query_hits`); esse envelope entrou no latent-lynx em `c919a8a`.

`KP_LYNX_DB` seleciona o arquivo de banco. Sem definir, a ferramenta usa `~/.cache/kp-lynx/kp.db`. Se o arquivo não existir, `kp-lynx-query` tenta construí-lo (JSONL do Quati via `pwsh`, depois `latent-lynx --input`). `--reindex` força rebuild. Banco já construído com os comandos abaixo é consultado como está quando o arquivo existe e `--reindex` está ausente.

Embedder: `KP_LYNX_EMBEDDER`, padrão `mock`, que não é semântico (o `kp-lynx-query` avisa no stderr). `candle` é semântico e exige `KP_LYNX_MODEL_DIR`, um diretório local do modelo que nunca é baixado, e um `latent-lynx` compilado com `--features candle`. Sem o diretório, `available` é false antes de o `latent-lynx` rodar, e o índice existente fica. O `kp-striker` lê as mesmas duas variáveis ao indexar o relatório.

O JSON também traz `embedder` e `semantic` (true só com `candle`). Ele é ASCII: caractere acentuado sai como escape `\uXXXX`.

## 4. Reprodução mínima

Requer `kp-redact`, `latent-lynx` no `PATH` ou `KP_LYNX_BIN`, e `kp-lynx-query`. Sem Maestro, sem Vicuna, sem Zero.

A entrada deve seguir o formato **registro de arquivo Quati/Lynx** (`type`, `relPath`, `excerptStatus`, `excerpt`). Sem `"type":"file"` e `"excerptStatus":"EXCERPT_OK"`, latent-lynx ignora a linha (`skip (non-file type)`) e sai com código 2 (#259 (dev repo issues #259)).

```bash
mkdir -p /tmp/kp-pipe && cd /tmp/kp-pipe
printf '%s\n' \
  '{"type":"file","relPath":"notes/ssh.md","fullName":"/tmp/kp-pipe/notes/ssh.md","excerptStatus":"EXCERPT_OK","excerpt":"OpenSSH 9.6 on port 22"}' \
  > corpus.jsonl
kp-redact < corpus.jsonl > corpus.redacted.jsonl
export KP_LYNX_EMBEDDER=mock
latent-lynx --input corpus.redacted.jsonl --db ./lynx.db --embedder mock
# stderr (exemplo): lynx: embedder=mock-sha256-384 db=./lynx.db
# stderr (exemplo): lynx: done accepted=1 stored=1
latent-lynx --query "OpenSSH" --db ./lynx.db --top-k 3 --embedder mock 2>/dev/null
# stdout (medido em 2026-10-06, latent-lynx bc77a56, envelope de c919a8a, embedder mock):
#   {"contract_version":"1.0.0","kind":"lynx_query_hits","hits":[{"id":"notes/ssh.md","excerpt":"OpenSSH 9.6 on port 22","locator":{"path":"notes/ssh.md","chunk_index":0},"score":0.061013876465077894,"distance":15.389714241027832,"chunk_index":0}]}
KP_LYNX_DB=./lynx.db KP_LYNX_BIN=latent-lynx kp-lynx-query --query "OpenSSH" --top-k 3
# stdout (mesma execução, após correção #259 e antes dos campos `embedder` e `semantic`; sem as quebras de linha):
#   {"available":true,"hits":[{"path":"notes/ssh.md","distance":15.389714241027832,"excerpt":"OpenSSH 9.6 on port 22","score":0.061013876465077894}]}
```

Registrado em 2026-10-06 contra o **latent-lynx** `bc77a566f2b94331494e9cad5aeddf055b7795f8` (o envelope `lynx_query_hits` entrou em `c919a8a`). O embedder foi **mock**, não candle. `latent-lynx --help` continua sendo a referência de flags do binário que você compilou.

## 5. Fora deste pipe

- **[Data Boar](https://github.com/DataBoar/data-boar)** classifica achados. Não é este índice de retrieval. Documentação do produto fica no USAGE daquele repositório.
- **[Sage Remora](https://github.com/DataBoar/sage-remora)**, **[License Studio](https://github.com/DataBoar/license-studio)** e sidecars de **[atestação](https://github.com/DataBoar/homing-robin)** decidem identidade e grants. Não indexam trechos. Ver `kp-license-check(1)`.
- Scan de templates com **[nuclei](https://github.com/projectdiscovery/nuclei)** e recon com **[nmap](https://nmap.org/)** são outras pernas (`kp-template-scan`, `kp-recon`). Não escrevem o banco Lynx.

Ver também: [`docs/USAGE.md`](USAGE.md) (`kp-redact`, `kp-lynx-query`, `kp-deep-test`).

## Done when (issue #189)

| Critério                                                             | Status                                                                                                                    |
| ---                                                                  | ---                                                                                                                       |
| README aponta `PIPE.md`                                              | Feito (seção de camadas opcionais do README)                                                                              |
| Fixture do §4 no formato JSONL Quati/Lynx real                       | Feito (este arquivo, 2026-09-26)                                                                                          |
| §4 executado ponta a ponta com `latent-lynx` + `kp-lynx-query` reais | **Feito** em 2026-10-06 — embedder mock; stderr do index `lynx: done accepted=1 stored=1`; envelope da query e hit do `kp-lynx-query` como no §4 (`bc77a56`) |
| Operador reproduz só com PIPE + `latent-lynx --help`                 | **Não verificado por CI** — depende de build local do Lynx                                                                |
| Caminho candle / embedder não-mock                                   | **Não testado** nesta passagem                                                                                            |
| `./scripts/check-all.sh` completo na fatia só-docs                   | Driver roda no fim do épico                                                                                               |
